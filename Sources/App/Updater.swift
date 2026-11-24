import AppKit
import Observation

/// Updates come from the git clone Macintake was built from (Info.plist `MacintakeSource`), through its
/// `scripts/update.sh`, or for a copy installed from a disk image from the newest GitHub release, through the same
/// script inside the bundle (`Contents/Resources/scripts`), in two halves:
///
/// - **prepare**, every 2 hours while Macintake runs (Automatically and Download Only): fetch, and when the clone's
///   upstream is ahead of this build, build that commit into a stage (`~/Library/Caches/Macintake/update-source`, or `update-release` for a copy from a disk image). Nothing
///   installed changes. Only commits signed by the publisher's key, pinned at install, are built or installed. A
///   copy from a disk image downloads the newest release instead, only when its checksums are signed by a trusted
///   key and it is newer.
/// - **install**, once a stage is ready: Macintake quits, the installer fast-forwards the clone, swaps in the staged
///   app, restarts the recorder and opens Macintake again. Automatically does this as soon as the stage is ready (at
///   launch too). Otherwise you choose Restart to Update.
///
/// Manually only fetches and compares, when you click Check for Updates; Download and Install then prepares and installs in
/// one go. Everything about updates is shown in Settings (`UpdatesSection`).
@MainActor @Observable
final class Updater {
    /// The commit this build is from ("+" when it had local changes), and the clone it came from.
    static let commit = Bundle.main.object(forInfoDictionaryKey: "MacintakeCommit") as? String
    static let source = Bundle.main.object(forInfoDictionaryKey: "MacintakeSource") as? String

    /// The Updates setting. Changing it reschedules the checks.
    var mode: UpdateMode = UpdateMode.stored(UserDefaults.standard.string(forKey: "updates")) {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: "updates")
            start()
            refresh()
        }
    }

    /// The update waiting, if any, and what its button says.
    private(set) var state = UpdateState.none
    var available: Bool { state != .none }
    /// A check or download is running.
    private(set) var checking = false
    /// How the last check went, as one short line; nil before any.
    private(set) var lastResult: String?
    /// The last check or prepare found the clone's history diverged from its source: it can't update by itself.
    private(set) var diverged = false
    /// The last check or prepare found new commits not signed by a key pinned at install: nothing was built.
    private(set) var unsigned = false

    /// In Manually mode, a check found a newer version that isn't downloaded yet.
    @ObservationIgnored private var newer = false
    @ObservationIgnored private var installing = false
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var waiting: [@MainActor (UpdateCheck) -> Void] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let script: URL?
    /// Where updates come from; nil for a build without a clone (a downloaded ZIP).
    @ObservationIgnored let origin: UpdateOrigin?
    @ObservationIgnored private let stage: URL
    private static let log = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Macintake/update.log")

    init() {
        // The clone's script; for a copy installed from a disk image, the one inside the bundle, which updates from
        // the newest GitHub release.
        let clone = Self.source.map { URL(filePath: $0).appending(path: "scripts/update.sh") }
        let bundled = Bundle.main.resourceURL?.appending(path: "scripts/update.sh")
        let usable = { (url: URL?) in url.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false }
        if usable(clone), let source = Self.source {
            script = clone
            origin = .clone(source)
        } else if usable(bundled) {
            script = bundled
            origin = .releases
        } else {
            script = nil
            origin = nil
        }
        stage = URL.cachesDirectory.appending(path: "Macintake/\((origin ?? .releases).stage)", directoryHint: .isDirectory)
        refresh()
    }

    /// False for a build without a clone (a downloaded ZIP), which has nothing to update from.
    var supported: Bool { script != nil }

    /// The commit a prepared update was built from, when one is waiting: the stage holds an app built from a
    /// commit other than this one.
    private var staged: String? {
        guard script != nil, FileManager.default.fileExists(atPath: stage.appending(path: "Macintake.app").path),
              let staged = try? String(contentsOf: stage.appending(path: "commit"), encoding: .utf8)
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !staged.isEmpty, staged != Self.commit?.trimmingCharacters(in: ["+"]) else { return nil }
        return staged
    }

    private var ready: Bool { staged != nil }

    /// The prepared commit Automatically last tried to install by itself. Still being on the old build with that
    /// same commit staged means the install didn't take, and it isn't retried by itself.
    private static var tried: String? {
        get { UserDefaults.standard.string(forKey: "updateTried") }
        set { UserDefaults.standard.set(newValue, forKey: "updateTried") }
    }

    /// Recomputes `state` from the stage and what the checks found.
    private func refresh() {
        state = UpdateState.current(mode: mode, ready: ready, newer: newer)
    }

    // MARK: Schedule

    /// Prepares now if the last check is older than the interval, then every interval while Macintake runs. Does
    /// nothing in Manually mode. Called at launch and again when the mode changes.
    func start() {
        timer?.invalidate()
        timer = nil
        refresh()
        guard script != nil, mode != .manual else { return }
        if installIfAutomatic() { return }
        let checked = (try? stage.appending(path: "checked").resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        if UpdatePolicy.due(lastChecked: checked) { prepare() }
        let timer = Timer(timeInterval: UpdatePolicy.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepare() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Checking and preparing

    /// Check for Updates, from Settings. Checks now whatever the mode. In Manually mode it only checks, and Settings then
    /// offers Download and Install. Otherwise it also downloads, and Settings offers Restart to Update (or
    /// Automatically installs it).
    func checkNow() {
        guard script != nil, !checking, !installing else { return }
        checking = true
        lastResult = nil
        let report: @MainActor (UpdateCheck) -> Void = { [weak self] check in
            guard let self else { return }
            self.checking = false
            self.lastResult = UpdateActivity(check).status(self.state, diverged: self.diverged, unsigned: self.unsigned)
        }
        if mode == .manual { check(then: report) } else { prepare(then: report) }
    }

    /// Fetches and compares only, for Manually mode. Nothing is downloaded or built.
    private func check(then: @escaping @MainActor (UpdateCheck) -> Void) {
        guard let script else { return then(.failed) }
        let process = run(script, ["check"])
        process.terminationHandler = { [weak self] process in
            let check = UpdateCheck(status: process.terminationStatus)
            Task { @MainActor in
                self?.newer = check == .available
                if check != .offline, check != .failed {
                    self?.diverged = check == .diverged
                    self?.unsigned = check == .unsigned
                }
                self?.refresh()
                then(check)
            }
        }
        if (try? process.run()) == nil { then(.failed) }
    }

    /// Fetches and, when there is something new, builds it into the stage. `then` gets the result. A prepare
    /// already under way (the 2-hourly one, say) is joined rather than started twice.
    private func prepare(then: (@MainActor (UpdateCheck) -> Void)? = nil) {
        if let then { waiting.append(then) }
        guard let script, !preparing, !installing else { if script == nil { finish(.failed) }; return }
        let process = run(script, ["prepare"])
        process.qualityOfService = .utility
        process.terminationHandler = { [weak self] process in
            let check = UpdateCheck(status: process.terminationStatus)
            Task { @MainActor in self?.finish(check) }
        }
        preparing = (try? process.run()) != nil
        if !preparing { finish(.failed) }
    }

    private func finish(_ check: UpdateCheck) {
        preparing = false
        if check != .offline, check != .failed {
            diverged = check == .diverged
            unsigned = check == .unsigned
        }
        refresh()
        let callbacks = waiting
        waiting = []
        callbacks.forEach { $0(check) }
        installIfAutomatic()
    }

    // MARK: Installing

    /// Automatically: installs a ready update now. Called at launch and after every prepare. Returns whether
    /// Macintake is quitting into the installer.
    @discardableResult
    private func installIfAutomatic() -> Bool {
        guard !installing,
              UpdatePolicy.installsByItself(mode: mode, ready: ready, alreadyTried: staged != nil && staged == Self.tried)
        else { return false }
        Self.tried = staged
        return install()
    }

    /// Download and Install, or Restart to Update, was clicked.
    func restartToUpdate() {
        guard UpdatePolicy.canRestart(ready: ready, newer: newer) else { return }
        install()
    }

    /// Starts the installer, which waits for Macintake to exit, installs the newest commit (preparing it first
    /// unless the stage is fresh) and opens Macintake again whatever happens; then quits.
    /// Info.plist must not set NSSupportsSuddenTermination: macOS ends whatever such an app started 3 seconds after it
    /// quits, which would stop the installer halfway.
    @discardableResult
    private func install() -> Bool {
        guard let script, !installing, (try? run(script, ["install", "--after", String(getpid())]).run()) != nil else {
            lastResult = UpdateActivity.failed.status(state)
            return false
        }
        installing = true
        timer?.invalidate()
        NSApp.terminate(nil)
        return true
    }

    /// A process for the script with its output appended to update.log (trimmed once it passes 512 KB).
    private func run(_ script: URL, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = script
        process.arguments = arguments
        let manager = FileManager.default
        try? manager.createDirectory(at: Self.log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: Self.log.path))?[.size] as? Int, size > 512 * 1024 {
            try? manager.removeItem(at: Self.log)
        }
        if !manager.fileExists(atPath: Self.log.path) { manager.createFile(atPath: Self.log.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: Self.log) else { return process }
        handle.seekToEndOfFile()
        process.standardError = handle
        process.standardOutput = handle
        return process
    }
}
