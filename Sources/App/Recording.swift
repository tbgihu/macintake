import AppKit
import Observation
import ServiceManagement

/// The background recorder: a per-user launch agent (`~/Library/LaunchAgents/io.github.tbgihu.macintake.recorder.plist`)
/// that runs the bundle's `MacintakeRecorder` from login to shutdown, whether Macintake is open or not. macOS lists
/// it under Macintake in System Settings › General › Login Items & Extensions (`AssociatedBundleIdentifiers`), and
/// turning it off there is respected.
///
/// A plain launch agent rather than an `SMAppService` one: for an app signed on this Mac (no team), macOS pins a
/// registered agent to the exact build it was registered with and refreshes that pin asynchronously, so every
/// update would race it. A launch agent names the recorder by its path. launchd still pins a loaded agent's launch
/// constraint to the build it loaded (`managed LWCR`), so after an update the agent is loaded again, not just
/// restarted: restarted, the new build fails to launch (`OS_REASON_CODESIGNING`) until the next login.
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

    /// Installs the agent if it is missing or names another recorder (an app moved elsewhere), and starts it.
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

    /// Writes the agent's plist for this app's recorder, loads it if it isn't, and with `restart` loads it again so a
    /// new build's recorder runs (install.sh and update.sh, through `Macintake --register`).
    @discardableResult
    nonisolated static func install(restart: Bool) -> Result<Void, Failure> {
        let program = Bundle.main.bundleURL.appending(path: "Contents/MacOS/MacintakeRecorder").path
        let agent: [String: Any] = [
            "Label": Paths.recorder,
            "ProgramArguments": [program],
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
            if loaded && (restart || current != data) {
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
