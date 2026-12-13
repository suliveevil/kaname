import AppKit
import Dispatch
import Foundation

/// The write end the signal handler posts to. File scope because the handler cannot be
/// `@MainActor` and cannot capture anything.
nonisolated(unsafe) private var terminationWriteEnd: Int32 = -1

/// Makes `kill`/`pkill`/logout stop the app the way ⌘Q does.
///
/// Two separate defects are fixed here, and neither is visible from inside the app:
///
/// **The inherited mask.** A process started from a shell that blocks `SIGTERM` passes that
/// mask to its children. The app then cannot be stopped at all: every signal is delivered
/// and stays pending forever, so `pkill -x Kaname` looks like a no-op and a logout hangs.
/// This is the one place it can be repaired, because the mask is set before `main` runs.
/// (Observed 2026-12-13: an instance launched from an agent shell — whose own mask blocks
/// nineteen signals — survived `SIGTERM`, `SIGUSR1` and repeated `pkill`, and only `kill -9`
/// ended it.)
///
/// **The unhandled default action.** With the signal delivered and no handler, the kernel
/// kills the process outright. `applicationWillTerminate` never runs, so
/// `CrashReporter.markCleanExit` never deletes the sentinel and the next launch reports a
/// phantom "unexpected exit, no report".
///
/// A `sigaction` handler plus a self-pipe, rather than a blocked mask or `SIG_IGN`: an
/// ignored disposition and a blocked mask are both inherited across `exec`, which would
/// hand the app's own children a `SIGTERM` they ignore — `Process.terminate()` on
/// `karabiner_cli` is exactly that call, and a child that ignores it is a wedged quit. A
/// handler is reset to the default disposition on `exec`, so children are unaffected.
@MainActor
enum TerminationSignal {
    /// Held for the process lifetime: a released source stops reading.
    private static var reader: DispatchSourceRead?

    /// Called from `AppDelegate.init`, beside `CrashReporter.install()`: both have to be in
    /// place before the first store touches disk, and before any thread can be told to stop.
    static func install() {
        // Drop whatever the launcher blocked. Without this the handler below is armed but
        // never runs — the signal never leaves the pending set.
        var inherited = sigset_t()
        sigemptyset(&inherited)
        pthread_sigmask(SIG_SETMASK, &inherited, nil)

        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else {
            Diag.error(.exit, "SIGTERM: no self-pipe (\(String(cString: strerror(errno)))); "
                + "the app can only be stopped with SIGKILL")
            return
        }
        let readEnd = descriptors[0]
        terminationWriteEnd = descriptors[1]

        var action = sigaction()
        action.__sigaction_u.__sa_handler = terminationSignalHandler
        sigemptyset(&action.sa_mask)
        // Restart interrupted reads instead of surfacing EINTR to whatever loop was running.
        action.sa_flags = SA_RESTART
        guard sigaction(SIGTERM, &action, nil) == 0 else {
            Diag.error(.exit, "SIGTERM: sigaction refused (\(String(cString: strerror(errno))))")
            return
        }

        // The handler only writes a byte: `terminate` reaches AppKit, allocates, and talks to
        // other threads, none of which is async-signal-safe. The read source gets the byte
        // onto the main queue, where the shutdown sequence already lives.
        let reader = DispatchSource.makeReadSource(fileDescriptor: readEnd, queue: .main)
        reader.setEventHandler {
            var byte: UInt8 = 0
            _ = read(readEnd, &byte, 1)
            Diag.info(.exit, "SIGTERM received: quitting through the normal shutdown path")
            NSApp.terminate(nil)
        }
        reader.resume()
        Self.reader = reader
    }
}

/// Global and capture-free, and restricted to `write`: the only async-signal-safe thing that
/// can be said to the app from a signal handler is "look at the pipe".
nonisolated private func terminationSignalHandler(_: Int32) {
    var byte: UInt8 = 1
    _ = write(terminationWriteEnd, &byte, 1)
}