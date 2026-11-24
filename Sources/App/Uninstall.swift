import ServiceManagement

/// What `make uninstall` asks the app to undo: the recorder's launch agent, and the app's login item if it ever had
/// one. Each step is reported as uninstall.sh reports its own: true when nothing failed.
@MainActor
enum Uninstall {
    static func run() async -> Bool {
        var ok = true
        func say(_ state: String, _ what: String) {
            print("  " + state.padding(toLength: 9, withPad: " ", startingAt: 0) + " " + what)
            if state == "failed" { ok = false }
        }
        if Recording.loaded || FileManager.default.fileExists(atPath: Recording.plist.path) {
            Recording.remove() ? say("removed", "the recorder") : say("failed", "the recorder")
        }
        if SMAppService.mainApp.status != .notRegistered {
            do { try await SMAppService.mainApp.unregister(); say("removed", "the login item") }
            catch { say("failed", "the login item: \(error.localizedDescription)") }
        }
        return ok
    }
}
