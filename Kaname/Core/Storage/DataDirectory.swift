import Foundation
import os

/// Durable, bundle-id-independent data location.
///
/// UserDefaults lives inside the app's preference domain and is easy to lose when the app is
/// reinstalled under a different signature or bundle identifier, so settings and statistics
/// live in `~/Library/Application Support/Kaname` as plain JSON files with atomic writes.
/// Everything that can be rebuilt lives where macOS expects to find it and can delete it:
/// caches under `~/Library/Caches`, logs and crash reports under `~/Library/Logs`.
///
/// `nonisolated` for the same reason as `PermissionCenter`: this is pure path arithmetic
/// (`FileManager` lookup + `appendingPathComponent`) with no mutable state, and it is read
/// from the file-log queue and the crash handler as well as the main thread.
/// Under `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` a default-argument value like
/// `DataDirectory.logsURL` in a `nonisolated` type's `init` is otherwise an error:
/// the default expression would be main-actor-isolated.
nonisolated enum DataDirectory {
    /// The product name, not the bundle identifier: the two files kept here are the only copy
    /// of the user's settings and statistics, and a folder named after the app survives a
    /// change of signature or identifier that would orphan a bundle-id folder.
    static let folderName = "Kaname"
    /// The disposable locations use the identifier instead, because losing them costs nothing
    /// and it is the spelling macOS itself writes there.
    static let bundleID = "com.suliveevil.kaname"

    static var baseURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
    }

    /// Settings and statistics — the only files here that a scan or a reinstall cannot rebuild.
    static var url: URL {
        baseURL.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Derived data: menu scans and the last cross-app conflict scan.
    static var cachesURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    /// Diagnostics: the daily log, the action mirror, the session sentinel and crash reports.
    static var logsURL: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
    }

    /// Crash reports. A folder of its own under the log folder rather than
    /// `~/Library/Logs/DiagnosticReports`, which is where the system's own `.ips` reports land
    /// and which this app has no business writing into.
    static var crashURL: URL {
        logsURL.appendingPathComponent("crash", isDirectory: true)
    }

    static func ensureExists() {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            Diag.error(.settings, "could not create \(url.path): \(error.localizedDescription)")
        }
    }

    /// Moves what earlier versions kept beside `settings.json` to where macOS expects caches
    /// and logs.
    ///
    /// Must run before anything resolves a log, crash or cache path, because those paths are
    /// captured at launch: a move that ran afterwards would leave a store writing into the
    /// folder it was supposed to leave. Every step is a no-op once the old files are gone, so
    /// a move that fails for a real reason repeats on the next launch instead of being lost.
    static func migrateLegacyLayout() {
        let legacy = url
        relocate(
            contentsOf: legacy.appendingPathComponent("logs", isDirectory: true),
            to: logsURL
        )
        relocate(contentsOf: legacy.appendingPathComponent("crash", isDirectory: true), to: crashURL)
        relocate(
            file: legacy.appendingPathComponent("conflicts-cache.json"),
            to: cachesURL.appendingPathComponent("conflicts-cache.json")
        )
        // Menu scans expire after ten minutes and a scan rebuilds them, so the old folder is
        // dropped rather than moved.
        do {
            try FileManager.default.removeItem(at: legacy.appendingPathComponent("menu-cache", isDirectory: true))
        } catch CocoaError.fileNoSuchFile {
            // The normal case: nothing to clean up.
        } catch {
            Diag.error(.settings, "could not remove the old menu cache: \(error.localizedDescription)")
        }
    }

    private static func relocate(contentsOf source: URL, to destination: URL) {
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: source,
                includingPropertiesForKeys: nil
            )
        } catch CocoaError.fileNoSuchFile {
            // The normal case: this version never wrote there.
            return
        } catch {
            Diag.error(.settings, """
                could not read the old \(source.lastPathComponent) folder to move it: \
                \(error.localizedDescription)
                """)
            return
        }
        for item in contents {
            relocate(file: item, to: destination.appendingPathComponent(item.lastPathComponent))
        }
        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            Diag.error(.settings, """
                could not remove the emptied \(source.lastPathComponent) folder: \
                \(error.localizedDescription)
                """)
        }
    }

    /// Moves one file, letting a copy already at `destination` win: the same name in both
    /// places is the same artifact, and the one in its proper place is the newer one.
    private static func relocate(file source: URL, to destination: URL) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path) else { return }
        do {
            try manager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: source)
            } else {
                try manager.moveItem(at: source, to: destination)
            }
        } catch {
            Diag.error(.settings, """
                could not move \(source.lastPathComponent) to \(destination.path): \
                \(error.localizedDescription)
                """)
        }
    }
}

/// Small JSON file store: atomic writes, corrupt files preserved next to the original.
///
/// `nonisolated` and `Sendable` on purpose: it carries no mutable state (a file name and a
/// directory), and `UsageStore` runs its writes on a background utility queue. Under
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, an unannotated store would be main-actor
/// isolated, so a GCD block that calls `save` off the main thread fails the runtime executor
/// check and traps. The directory is injected (defaulting to the app data folder) so tests can
/// point the store at a temporary location instead of touching Application Support.
nonisolated struct JsonFileStore: Sendable {
    let fileName: String
    let directory: URL

    init(fileName: String, directory: URL = DataDirectory.url) {
        self.fileName = fileName
        self.directory = directory
    }

    var fileURL: URL { directory.appendingPathComponent(fileName) }

    func load<T: Decodable>(_ type: T.Type) -> T? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            // First launch: the caller writes the file eagerly right after this.
            return nil
        } catch {
            // Not the same as a missing file, and the caller cannot tell the two apart: it
            // falls back to defaults and writes them, which replaces what is on disk.
            Diag.error(.settings, """
                \(fileName) exists but could not be read (\(error.localizedDescription)); \
                the caller will fall back to defaults
                """)
            return nil
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it: it is the only copy of the
            // user's settings or statistics, and a bug in decoding must not destroy it.
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL
                .deletingPathExtension()
                .appendingPathExtension("corrupt-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: backup)
                Diag.error(.settings, """
                    \(self.fileName) could not be decoded \
                    (\(error.localizedDescription)); kept as \
                    \(backup.lastPathComponent)
                    """)
            } catch {
                Diag.error(.settings, """
                    \(self.fileName) could not be decoded and could not be moved aside: \
                    \(error.localizedDescription)
                    """)
            }
            return nil
        }
    }

    func save<T: Encodable>(_ value: T) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(value)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // A failed write used to look exactly like a successful one: the setting stayed on
            // screen and reverted at the next launch, with nothing anywhere to explain it.
            Diag.error(.settings, """
                could not write \(self.fileName): \
                \(error.localizedDescription)
                """)
        }
    }
}
