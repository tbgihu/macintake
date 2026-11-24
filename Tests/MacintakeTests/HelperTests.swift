import Foundation
import Testing
@testable import MacintakeCore

/// The recorder's one place outside every copy of the app (`Helper`): which copy's recorder goes there, and how it is
/// put there. Each test uses a support folder of its own; nothing of this Mac's Macintake is read or changed.
struct HelperTests {
    private static let this = Helper.Stamp(version: "0.2.0", build: 10)

    @Test(arguments: [
        ("nothing there", nil, true, false, Helper.Plan.install),
        ("this copy's recorder", "0.2.0 10", true, false, .keep),
        ("this version, other bytes (a local build)", "0.2.0 10", false, false, .install),
        ("an older copy's", "0.1.0 4", false, false, .install),
        ("the same version from fewer commits", "0.2.0 9", false, false, .install),
        ("a newer copy's", "0.3.0 2", false, false, .keepNewer(Helper.Stamp(version: "0.3.0", build: 2))),
        ("the same version from more commits", "0.2.0 11", false, false, .keepNewer(Helper.Stamp(version: "0.2.0", build: 11))),
        ("a newer copy's, with DOWNGRADE=1", "0.3.0 2", false, true, .install),
    ] as [(String, String?, Bool, Bool, Helper.Plan)])
    func plan(_ situation: String, _ installed: String?, _ same: Bool, _ downgrade: Bool, _ expected: Helper.Plan) {
        #expect(Helper.plan(installed: installed.flatMap(Helper.Stamp.init), this: Self.this, same: same,
                            downgrade: downgrade) == expected, "\(situation)")
    }

    @Test func stampsReadAsWritten() {
        #expect(Helper.Stamp("0.1.0 12\n") == Helper.Stamp(version: "0.1.0", build: 12))
        #expect(Helper.Stamp(version: "0.1.0", build: 12).text == "0.1.0 12\n")
        #expect(Helper.Stamp("") == nil)
        #expect(Helper.Stamp("0.1.0") == nil)
        #expect(Helper.Stamp("0.1.0 x") == nil)
    }

    /// The recorder goes to Recorder/ in the support folder with its stamp beside it, replacing the one there in one
    /// rename, and is read back; the history beside it is left alone.
    @Test func itIsPutInPlace() throws {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let support = scratch.appending(path: "Application Support/Macintake")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("history".utf8).write(to: support.appending(path: "Macintake.sqlite"))
        let recorder = scratch.appending(path: "Macintake.app/Contents/MacOS/MacintakeRecorder")
        try FileManager.default.createDirectory(at: recorder.deletingLastPathComponent(), withIntermediateDirectories: true)

        #expect(Helper.installed(support: support) == nil)
        for (version, bytes) in [("0.1.0", "old"), ("0.2.0", "new")] {
            try Data(bytes.utf8).write(to: recorder)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: recorder.path)
            try Helper.install(recorder, stamp: Helper.Stamp(version: version, build: 3), support: support)
        }
        #expect(Helper.executable(support: support).path.hasSuffix("Application Support/Macintake/Recorder/MacintakeRecorder"))
        #expect(try String(contentsOf: Helper.executable(support: support), encoding: .utf8) == "new")
        #expect(Helper.installed(support: support) == Helper.Stamp(version: "0.2.0", build: 3))
        #expect(FileManager.default.isExecutableFile(atPath: Helper.executable(support: support).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: Helper.folder(support: support).path).sorted()
                == ["MacintakeRecorder", "version"])
        #expect(try String(contentsOf: support.appending(path: "Macintake.sqlite"), encoding: .utf8) == "history")
    }
}

/// The guided sheet for the recorder's approval, and the colours of warnings.
struct ApprovalTests {
    @Test func theSheetGuides() {
        let approval = Approval.recorder
        #expect(approval.steps.count >= 3)
        #expect(approval.steps.first?.contains(approval.button) == true)
        #expect(approval.steps.last?.contains("closes by itself") == true)
        #expect(approval.pane.absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        #expect(!approval.dragsApp)                     // Allow in the Background takes no app added by hand
        #expect(Approval.pollInterval <= 2)
        for text in approval.steps + [approval.title, approval.button, approval.waiting] {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}") && !text.contains("\u{00B7}"))
        }
    }

    /// Warning marks read at WCAG AA (4.5:1) on every background of their appearance.
    @Test func warningsMeetAA() {
        for background in StatusText.backgrounds.light { #expect(StatusText.warning.light.contrast(with: background) >= StatusText.minimum) }
        for background in StatusText.backgrounds.dark { #expect(StatusText.warning.dark.contrast(with: background) >= StatusText.minimum) }
    }

    /// The banner's text on its tint reads at WCAG AA in light and dark mode.
    @Test func bannerTextMeetsAA() {
        let lowest = Banner.lowestContrast
        #expect(lowest.light >= StatusText.minimum)
        #expect(lowest.dark >= StatusText.minimum)
    }

    @Test func contrastIsWCAGs() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(0xFF9500).contrast(with: RGB(0xFFFFFF)) < StatusText.minimum)     // why the system orange isn't used
        #expect(RGB(0xFFFFFF).over(RGB(0x000000), alpha: 0.5) == RGB(0x808080))
    }

    @Test func updatesSayWhereFrom() {
        #expect(UpdateOrigin.clone("/Users/someone/src/macintake").summary(home: "/Users/someone")
                == "Updates from signed commits of ~/src/macintake")
        #expect(UpdateOrigin.releases.summary() == "Updates from signed releases on GitHub")
        #expect(UpdateOrigin.releases.stage == "update-release")
    }
}
