#if DEBUG
import AppKit
import SwiftUI

/// Debug builds only: `Macintake --snapshot <dir> [--scope day|week|month|year|all] [--source all|battery|adapter] [--power] [--hover]` renders the
/// window's content and Settings from the live database to PNGs, light and dark, for reviewing the design without
/// screen-recording permission. `--hover` shows each chart's readout, as if its tallest bar and latest minute were hovered.
@MainActor
enum Snapshot {
    static func run(_ arguments: [String]) {
        let folder = URL(filePath: arguments[2])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
        // The choices below are the window's saved ones too: put them back afterwards.
        let saved = ["scope", "source", "metric"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }
        let model = Model()
        if let scope = value("--scope").flatMap(Scope.init) { model.scope = scope }
        if let source = value("--source").flatMap(Source.init) { model.source = source }
        if arguments.contains("--power") { model.metric = .power }
        let hover = arguments.contains("--hover")
        let recording = Recording()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            render(ContentView(model: model, recording: recording).environment(\.snapshotHover, hover),
                   size: CGSize(width: 1000, height: 1280),
                   to: folder.appending(path: "window-\(model.scope.rawValue)-\(name).png"))
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        render(SettingsView(model: model, recording: recording, updater: Updater()), size: CGSize(width: 520, height: 640),
               to: folder.appending(path: "settings.png"))
    }

    private static func render(_ view: some View, size: CGSize, to url: URL) {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
                              defer: false)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
