import Foundation

/// How updates arrive, the Updates setting. Automatically checks every 2 hours, prepares (fetches and builds) what
/// is new, and installs it as soon as it is ready. Download Only checks and prepares the same way, then installs
/// when you click Restart to Update. Manually checks only when you click Check for Updates.
enum UpdateMode: String, CaseIterable, Sendable {
    case automatic, downloadOnly = "download", manual

    var title: String {
        switch self {
        case .automatic: "Automatically"
        case .downloadOnly: "Download Only"
        case .manual: "Manually"
        }
    }

    /// The one line Settings shows under the setting.
    var note: String {
        switch self {
        case .automatic: "Downloads updates automatically and installs them as soon as they’re ready, then reopens Macintake if it was open."
        case .downloadOnly: "Downloads updates automatically and installs them when you click Restart to Update."
        case .manual: "Checks only when you click Check for Updates."
        }
    }

    /// The stored setting; anything unknown is Automatically.
    static func stored(_ raw: String?) -> UpdateMode {
        raw.flatMap(UpdateMode.init(rawValue:)) ?? .automatic
    }
}

/// The update shown in Settings: nothing to install, a newer version found but not downloaded (Manually), or one
/// downloaded and ready.
enum UpdateState: Equatable, Sendable {
    case none, download, restart

    /// What its button says.
    var title: String {
        switch self {
        case .none: ""
        case .download: "Download and Install"
        case .restart: "Restart to Update"
        }
    }

    var summary: String {
        switch self {
        case .none: ""
        case .download: "A new version of Macintake is available."
        case .restart: "A new version of Macintake is ready."
        }
    }

    /// One already downloaded (`ready`), or in Manually mode a newer version a check found (`newer`).
    static func current(mode: UpdateMode, ready: Bool, newer: Bool) -> UpdateState {
        guard ready || (mode == .manual && newer) else { return .none }
        return ready ? .restart : .download
    }
}

/// How a check or a prepare ended, from `update.sh`'s exit status: 0 done, 10 a newer version exists (check), 3
/// the remote couldn't be reached, 11 the clone's history diverged from its source (`relation` in scripts/lib.sh), so
/// only resetting it, which Macintake leaves to you, can update it, 12 a new commit isn't signed by the publisher's
/// key pinned at install (`verified` in scripts/lib.sh), so nothing of it is built or installed.
enum UpdateCheck: Equatable, Sendable {
    case done, available, offline, diverged, unsigned, failed

    init(status: Int32) {
        self = switch status {
        case 0: .done
        case 10: .available
        case 3: .offline
        case 11: .diverged
        case 12: .unsigned
        default: .failed
        }
    }
}

/// What a Check for Updates clicked in Settings is doing, or how it went.
enum UpdateActivity: Equatable, Sendable {
    case none, checking, downloading, upToDate, offline, diverged, unsigned, failed

    /// What Settings says of a diverged clone, instead of "up to date".
    static let divergedStatus = "Can’t update automatically: this copy’s history differs from the source."
    /// What to run in the clone to bring it back to its source.
    static let repair = "git fetch origin && git reset --hard origin/main && make install"
    /// What Settings says when the source's new commits aren't signed by a key pinned at install.
    static let unsignedStatus = "Update not installed: not signed by a trusted key. Details are in ~/Library/Logs/Macintake/update.log."

    var busy: Bool { self == .checking || self == .downloading }

    /// How a finished check is reported: "up to date" is shown only when no newer version is known.
    init(_ check: UpdateCheck) {
        self = switch check {
        case .done, .available: .upToDate
        case .offline: .offline
        case .diverged: .diverged
        case .unsigned: .unsigned
        case .failed: .failed
        }
    }

    /// The line Settings shows: progress first, then a known update, then a clone that can't be updated (`diverged`
    /// or `unsigned`: the last check or prepare, clicked or not, found so), then how the last check went.
    func status(_ update: UpdateState, diverged: Bool = false, unsigned: Bool = false) -> String {
        switch self {
        case .checking: "Checking for Updates…"
        case .downloading: "Downloading Update…"
        case _ where update != .none: update.summary
        case .diverged: Self.divergedStatus
        case .unsigned: Self.unsignedStatus
        case _ where diverged: Self.divergedStatus
        case _ where unsigned: Self.unsignedStatus
        case .upToDate: "Macintake is up to date."
        case .offline: "Couldn’t reach GitHub."
        case .failed: "Couldn’t check for updates. Details are in ~/Library/Logs/Macintake/update.log."
        case .none: ""
        }
    }
}

/// The decisions behind updates, apart from the processes and timers that carry them out.
enum UpdatePolicy {
    /// How often Automatically and Download Only look for an update.
    static let interval: TimeInterval = 2 * 3600

    /// Whether a prepare is due, the last one having finished at `lastChecked`. One in the future (the clock was
    /// set back) is due too, so a clock change can't stop updates.
    static func due(lastChecked: Date?, now: Date = Date()) -> Bool {
        guard let lastChecked, lastChecked <= now else { return true }
        return now.timeIntervalSince(lastChecked) >= interval
    }

    /// Whether to install without asking: in Automatically mode as soon as an update is ready, and only once per
    /// prepared commit, so an install that didn't take can't restart Macintake over and over. Restart to Update
    /// then remains.
    static func installsByItself(mode: UpdateMode, ready: Bool, alreadyTried: Bool) -> Bool {
        mode == .automatic && ready && !alreadyTried
    }

    /// Whether Download and Install, or Restart to Update, has anything to install.
    static func canRestart(ready: Bool, newer: Bool) -> Bool { ready || newer }
}

/// Where updates come from, as Settings says: a copy built from source updates from signed commits of its clone, one
/// from the disk image from signed GitHub releases. Each prepares its updates in a folder of its own in the caches.
enum UpdateOrigin: Equatable, Sendable {
    case clone(String)
    case releases

    /// The folder in ~/Library/Caches/Macintake (`stage` in scripts/lib.sh).
    var stage: String {
        switch self {
        case .clone: "update-source"
        case .releases: "update-release"
        }
    }

    /// "Updates from signed commits of ~/src/macintake".
    func summary(home: String = NSHomeDirectory()) -> String {
        switch self {
        case .clone(let path):
            "Updates from signed commits of \(path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)"
        case .releases: "Updates from signed releases on GitHub"
        }
    }
}
