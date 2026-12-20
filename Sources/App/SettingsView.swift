import SwiftUI

/// Settings (⌘,): whether the recorder runs, the recorded data, and updates. Each section is its rows, then a note in
/// small secondary text where one helps, then its buttons, trailing.
struct SettingsView: View {
    var model: Model
    var recording: Recording
    var updater: Updater

    // `State(initialValue:)` rather than the `@State` macro: the Command Line Tools ship no SwiftUI macro plugin.
    private let confirmDeleteState = State(initialValue: false)
    private let deleteErrorState = State<String?>(initialValue: nil)
    private var deleteError: String? { deleteErrorState.wrappedValue }
    private let guidingState = State(initialValue: false)

    var body: some View {
        Form {
            Section("Recording") {
                LabeledContent("Background recorder") {
                    HStack(spacing: 6) {
                        Circle().fill(dot).frame(width: 8, height: 8)
                        Text(status)
                    }
                }
                Note("Runs from login to shutdown, whether Macintake is open or not. It is listed under Macintake in Login Items.")
                if recording.state != .running {
                    HStack {
                        Spacer()
                        if recording.state == .needsApproval {
                            Button("Allow in System Settings…") { guidingState.wrappedValue = true }
                        } else {
                            Button("Start Recording") { recording.ensure() }
                        }
                    }
                }
            }
            Section("Data") {
                LabeledContent("Recorded since") {
                    Text(model.extent.map { $0.start.formatted(date: .abbreviated, time: .shortened) } ?? "Nothing yet")
                }
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Paths.database])
                    }
                    .disabled(!FileManager.default.fileExists(atPath: Paths.database.path))
                    .help("Show the database in Finder")
                    Spacer()
                    Button("Delete All Data…", role: .destructive) { confirmDeleteState.wrappedValue = true }
                        .disabled(model.extent == nil)
                }
            }
            UpdatesSection(updater: updater)
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { recording.refresh() }
        .sheet(isPresented: guidingState.projectedValue) { ApprovalSheet(recording: recording) }
        .confirmationDialog("Delete everything Macintake recorded?", isPresented: confirmDeleteState.projectedValue) {
            Button("Delete All Data", role: .destructive) {
                do { try model.deleteAll() } catch { deleteErrorState.wrappedValue = "\(error)" }
            }
        } message: {
            Text("The energy history can’t be recovered. Recording carries on from now.")
        }
        .alert("Couldn’t delete the data", isPresented: .constant(deleteError != nil)) {
            Button("OK") { deleteErrorState.wrappedValue = nil }
        } message: {
            Text(deleteError ?? "")
        }
    }

    private var status: String {
        switch recording.state {
        case .running: "Recording"
        case .needsApproval: "Turned off in Login Items"
        case .off: "Not running"
        case .failed(let message): message
        }
    }

    private var dot: Color {
        recording.state == .running ? .green : recording.state == .needsApproval ? .orange : .red
    }
}

/// A section's explanation: small, secondary, the same in every section.
struct Note: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }
}
