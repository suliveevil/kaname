import Foundation

/// Where `karabiner_cli` is, for the version of Karabiner-Elements that is installed.
///
/// Up to 16.x the installer put the CLI in `/Library/Application Support/org.pqrs/
/// Karabiner-Elements/bin/`, and that path is what Karabiner's own manual still shows. 17.0
/// ships it inside the app bundle at `Contents/Helpers/karabiner_cli` and no longer creates
/// the old `bin/` directory at all, so a hard-coded path silently stops finding it — the
/// panel signal then never reaches Karabiner and the only symptom is one warning per launch.
///
/// The order of the candidates follows the installed version, because that is what decides
/// which path exists; the other paths stay in the list as fallbacks, since a Homebrew install
/// links the CLI into its prefix and an upgrade can leave either layout behind. Nothing here
/// touches the disk except `installedVersion`, and `resolve` takes the executability test as a
/// parameter so the decision can be tested without a Karabiner install.
nonisolated enum KarabinerCLILocator {
    static let appBundlePath = "/Applications/Karabiner-Elements.app"

    /// Where 16.x and earlier install the CLI, and what Karabiner's documentation still says.
    static let legacyPath = "/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli"

    /// Homebrew links the CLI into its prefix; the prefix depends on the architecture.
    static let prefixPaths = ["/opt/homebrew/bin/karabiner_cli", "/usr/local/bin/karabiner_cli"]

    /// The first version whose installer puts the CLI inside the app bundle.
    static let firstBundleVersion = 17

    /// The 17.0 layout.
    static func helpersPath(appBundlePath: String = KarabinerCLILocator.appBundlePath) -> String {
        appBundlePath + "/Contents/Helpers/karabiner_cli"
    }

    /// The leading number of a version string: `17.0.0` and `v17` are both 17.
    static func majorVersion(_ version: String) -> Int? {
        let trimmed = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let head = trimmed.prefix { $0.isNumber }
        return head.isEmpty ? nil : Int(head)
    }

    /// `CFBundleShortVersionString` of the installed app, or nil when it is not installed or
    /// the plist cannot be read.
    static func installedVersion(appBundlePath: String = KarabinerCLILocator.appBundlePath) -> String? {
        let plist = URL(fileURLWithPath: appBundlePath)
            .appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    /// Every path worth trying, most likely first. `version` is what `installedVersion`
    /// returned; nil means the app bundle could not be read, so neither layout can be ruled
    /// out and the current one is tried first.
    static func candidates(
        version: String?,
        appBundlePath: String = KarabinerCLILocator.appBundlePath
    ) -> [String] {
        let helpers = helpersPath(appBundlePath: appBundlePath)
        let bundleFirst = majorVersion(version ?? "") ?? firstBundleVersion >= firstBundleVersion
        let layouts = bundleFirst ? [helpers, legacyPath] : [legacyPath, helpers]
        return layouts + prefixPaths
    }

    /// The first candidate that is an executable file, or nil when none is.
    static func resolve(
        version: String?,
        appBundlePath: String = KarabinerCLILocator.appBundlePath,
        isExecutable: (String) -> Bool
    ) -> String? {
        candidates(version: version, appBundlePath: appBundlePath).first(where: isExecutable)
    }
}
