import AppKit

/// Makes sure only one Macintake runs, whichever copy is opened. The first takes an exclusive lock on a file in the
/// per-user temporary folder and holds it for its lifetime; the kernel releases it on exit, crash included, so a
/// stale lock can't block a launch and two launches at the same moment can't both win. A later launch brings the
/// running one forward, then exits before opening a window.
enum Instance {
    nonisolated(unsafe) private static var descriptor: Int32 = -1

    static func claim() -> Bool {
        let folder = FileManager.default.temporaryDirectory.appending(path: Paths.identifier, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.appending(path: "instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return true }                    // without a lock file, still start
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return false }
        descriptor = fd                                       // kept open: the lock lasts as long as this process
        return true
    }

    /// Lets another launch claim it, before this one quits.
    static func release() {
        guard descriptor >= 0 else { return }
        close(descriptor)
        descriptor = -1
    }

    static func activateRunning() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Paths.identifier)
            .first { $0.processIdentifier != getpid() }?.activate()
    }
}
