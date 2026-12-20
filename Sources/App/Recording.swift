import AppKit
import Observation
import ServiceManagement

/// The background recorder: a per-user launch agent (`~/Library/LaunchAgents/io.github.tbgihu.macintake.recorder.plist`)
/// that runs `MacintakeRecorder` from login to shutdown, whether Macintake is open or not. macOS lists it under
/// Macintake in System Settings › General › Login Items & Extensions (`AssociatedBundleIdentifiers`), and turning it
/// off there is respected.
///
/// The recorder runs from one fixed place outside every copy of the app (`Helper`): each copy carries one in its
/// bundle and puts it there, with its version beside it, unless one put there by a newer Macintake is there. So the
/// agent stays the same whichever copy installed it and wherever that copy lives, and moving or replacing a copy
/// takes nothing from under it. The agent names the recorder by its path: macOS pins an agent registered through
/// `SMAppService` by an app with no team to the exact build it was registered with, and refreshes that pin only
/// asynchronously. launchd pins a loaded agent's launch constraint to the build it loaded (`managed LWCR`), so when
/// the recorder there changes the agent is loaded again, not just restarted: restarted, the new build fails to
/// launch (`OS_REASON_CODESIGNING`) until the next login.
@MainActor
@Observable
final class Recording {
    enum State: Equatable {
        case running, needsApproval, off, failed(String)
    }

    private(set) var state: State = .off

    nonisolated static var plist: URL {
        URL.libraryDirectory.appending(path: "LaunchAgents/\(Paths.recorder).plist")
    }

    nonisolated static var domain: String { "gui/\(getuid())" }

    init() {
        refresh()
    }

    /// Installs the agent if it is missing or names another recorder (one inside a copy, from before the recorder had
    /// a place of its own), puts this copy's recorder in place unless a newer one is there, and starts it.
    func ensure() {
        if case .failure(let error) = Self.install(restart: false) { state = .failed(error.description) }
        refresh()
    }

    func refresh() {
        if SMAppService.statusForLegacyPlist(at: Self.plist) == .requiresApproval {
            state = .needsApproval
        } else if Self.loaded {
            state = .running
        } else if case .failed = state {
        } else {
            state = .off
        }
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// Puts this copy's recorder in its place (`Helper.plan`), writes the agent's plist for it, loads it if it isn't,
    /// and loads it again when the recorder or the plist changed, or with `restart` (install.sh and update.sh, through
    /// `Macintake --register`). `downgrade` lets an older copy replace a newer one's recorder (`make install
    /// DOWNGRADE=1`).
    @discardableResult
    nonisolated static func install(restart: Bool, downgrade: Bool = false) -> Result<Void, Failure> {
        let info = Bundle.main.infoDictionary ?? [:]
        let stamp = Helper.Stamp(version: info["CFBundleShortVersionString"] as? String ?? "",
                                 build: Int(info["CFBundleVersion"] as? String ?? "") ?? 0)
        let target = Helper.executable()
        var replaced = false
        switch Helper.plan(installed: Helper.installed(), this: stamp,
                           same: FileManager.default.contentsEqual(atPath: bundled, andPath: target.path),
                           downgrade: downgrade) {
        case .install:
            do { try Helper.install(URL(filePath: bundled), stamp: stamp) }
            catch { return .failure(Failure(description: "couldn’t put the recorder in place: \(error.localizedDescription)")) }
            replaced = true
        case .keep, .keepNewer:
            break
        }
        let agent: [String: Any] = [
            "Label": Paths.recorder,
            "ProgramArguments": [target.path],
            "AssociatedBundleIdentifiers": [Paths.identifier],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "ThrottleInterval": 30,
        ]
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
            let current = try? Data(contentsOf: plist)
            if current != data {
                try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: plist, options: .atomic)
            }
            if loaded && (restart || replaced || current != data) {
                launchctl("bootout", "\(domain)/\(Paths.recorder)")
                for _ in 0..<50 where loaded { usleep(100_000) }        // gone once the recorder has quit
            }
            if !loaded {
                guard launchctl("bootstrap", domain, plist.path) == 0 || loaded else {
                    return .failure(Failure(description: "launchd didn't load the recorder"))
                }
            }
            return .success(())
        } catch {
            return .failure(Failure(description: error.localizedDescription))
        }
    }

    /// The recorder inside this copy, which it puts in place.
    nonisolated static var bundled: String {
        Bundle.main.bundleURL.appending(path: "Contents/MacOS/\(Helper.name)").path
    }

    /// Another copy takes over (`Macintake --retire`): stops the recorder and removes its agent when the agent still
    /// runs the recorder inside this copy, as it did before the recorder had a place of its own. One in its place is
    /// left running: the copy that takes over puts its own there.
    nonisolated static func retire() {
        guard let data = try? Data(contentsOf: plist),
              let agent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (agent["ProgramArguments"] as? [String])?.first == bundled else { return }
        _ = remove()
    }

    /// Stops the recorder and removes its agent (`Macintake --uninstall`).
    nonisolated static func remove() -> Bool {
        if loaded { launchctl("bootout", "\(domain)/\(Paths.recorder)") }
        try? FileManager.default.removeItem(at: plist)
        return !loaded
    }

    nonisolated static var loaded: Bool { launchctl("print", "\(domain)/\(Paths.recorder)") == 0 }

    @discardableResult
    nonisolated static func launchctl(_ arguments: String...) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
