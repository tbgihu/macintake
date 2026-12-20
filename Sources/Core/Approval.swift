import Foundation

/// A permission only you can give in System Settings, and the guided sheet that walks you through it: what to do,
/// step by step, a button that opens the exact pane, and a check every `pollInterval` while the sheet is open that
/// closes it by itself once the permission is given. Macintake needs one: its recorder allowed in the background,
/// when it is turned off there. That list has a switch for each app and takes no app added by hand, so the sheet
/// offers no app icon to drag.
public enum Approval: String, CaseIterable, Sendable {
    case recorder

    /// How often the sheet checks whether the permission was given. Only while the sheet is open.
    public static let pollInterval: TimeInterval = 1

    public var title: String { "Allow Macintake to Record in the Background" }

    /// What the button that opens System Settings says.
    public var button: String { "Open Login Items Settings" }

    /// The System Settings pane it opens.
    public var pane: URL { URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")! }

    /// Whether the sheet shows the app's icon to drag into a list in that pane.
    public var dragsApp: Bool { false }

    /// The steps, in order.
    public var steps: [String] {
        [
            "Click Open Login Items Settings below. System Settings opens at General › Login Items & Extensions.",
            "Under Allow in the Background, find Macintake and turn it on. macOS may ask for your password.",
            "Come back here: this closes by itself as soon as the recorder is allowed, and recording starts.",
        ]
    }

    /// What the sheet says while it waits.
    public var waiting: String { "Waiting for the recorder to be allowed…" }
}
