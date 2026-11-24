import AppKit
import SwiftUI

struct MacintakeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    // `State(initialValue:)` rather than the `@State` macro: the Command Line Tools ship no SwiftUI macro plugin.
    private let modelState = State(initialValue: Model())
    private let recordingState = State(initialValue: Recording())
    private let updaterState = State(initialValue: Updater())
    private var model: Model { modelState.wrappedValue }
    private var recording: Recording { recordingState.wrappedValue }
    private var updater: Updater { updaterState.wrappedValue }

    var body: some Scene {
        Window("Macintake", id: "main") {
            ContentView(model: model, recording: recording)
                .frame(minWidth: 720, minHeight: 600)
                .onAppear {
                    recording.ensure()
                    // A copy running from the disk image or a temporary path doesn't update in place.
                    if SingleCopy.installed { updater.start() }
                }
        }
        .defaultSize(width: 980, height: 760)
        .windowToolbarStyle(.unified)
        .commands { Commands(model: model) }

        Settings {
            SettingsView(model: model, recording: recording, updater: updater)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// One window, so closing it quits: the recorder keeps recording either way.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// The View menu's scopes and sources, and navigation through periods.
struct Commands: SwiftUI.Commands {
    var model: Model

    var body: some SwiftUI.Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(before: .toolbar) {
            ForEach(Array(Scope.allCases.enumerated()), id: \.element) { index, scope in
                Button(scope.title) { model.scope = scope }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            ForEach(Array(Source.allCases.enumerated()), id: \.element) { index, source in
                Button(source == .all ? "All Sources" : "From \(source.title)") { model.source = source }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }
            Divider()
            Button(model.metric == .energy ? "Show Average Power" : "Show Energy") {
                model.metric = model.metric == .energy ? .power : .energy
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
        }
        CommandMenu("Go") {
            Button("Previous") { model.step(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!model.canGoBack)
            Button("Next") { model.step(1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!model.canGoForward)
            Divider()
            Button("Today") { model.today() }
                .keyboardShortcut("t", modifiers: .command)
        }
    }
}
