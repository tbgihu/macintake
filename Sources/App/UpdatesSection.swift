import SwiftUI

/// The Updates section of Settings, a `Form` in the grouped style: the version this build is, the mode with its note,
/// how the last check went, and Check for Updates with the button for the update that is waiting.
struct UpdatesSection: View {
    @Bindable var updater: Updater

    var body: some View {
        Section("Updates") {
            LabeledContent("Version") {
                Text(Self.version).textSelection(.enabled)
            }
            Picker("Updates", selection: $updater.mode) {
                ForEach(UpdateMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(!updater.supported)
            Note(updater.supported ? updater.mode.note
                                   : "This copy of Macintake isn’t a git clone, so it can’t update itself.")
            if updater.supported, let status {
                Text(status).foregroundStyle(.secondary)
            }
            if updater.diverged {
                Text(UpdateActivity.repair)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            HStack {
                if updater.checking { ProgressView().controlSize(.small) }
                Spacer()
                if updater.available {
                    Button(updater.state.title) { updater.restartToUpdate() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Check for Updates") { updater.checkNow() }
                    .disabled(!updater.supported || updater.checking)
            }
        }
    }

    /// How the last check went, or the update that is waiting.
    private var status: String? {
        updater.lastResult ?? (updater.available ? updater.state.summary : nil)
    }

    /// "1.2.0 build 10 (abc123def456)".
    private static var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let commit = Updater.commit.map { " (\($0))" } ?? ""
        return "\(number) build \(build)\(commit)"
    }
}
