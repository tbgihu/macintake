import Foundation

/// The recorder's one place outside any copy of the app: `Recorder/MacintakeRecorder` in the support folder, with
/// `Recorder/version` beside it naming the Macintake that put it there ("0.1.0 12": version and build). Its launch
/// agent names that path, so it stays the same whichever copy installed it and wherever that copy is, and a copy
/// moved, replaced or sent to the Trash takes nothing from under it. The copy that wins (`Placement`) puts its own
/// recorder there, never over one a newer Macintake put there, and loads it again.
public enum Helper {
    public static let name = "MacintakeRecorder"

    public static func folder(support: URL = Paths.support) -> URL {
        support.appending(path: "Recorder", directoryHint: .isDirectory)
    }

    public static func executable(support: URL = Paths.support) -> URL { folder(support: support).appending(path: name) }

    public static func stampFile(support: URL = Paths.support) -> URL { folder(support: support).appending(path: "version") }

    /// The version and build of the Macintake that installed the recorder.
    public struct Stamp: Equatable, Sendable {
        public let version: String
        public let build: Int

        public init(version: String, build: Int) {
            self.version = version
            self.build = build
        }

        /// "0.1.0 12", as written; nil for anything else.
        public init?(_ text: String) {
            let parts = text.split(whereSeparator: \.isWhitespace)
            guard parts.count == 2, let build = Int(parts[1]) else { return nil }
            self.init(version: String(parts[0]), build: build)
        }

        public var text: String { "\(version) \(build)\n" }

        /// Ordered as installed copies are (`InstalledCopy.older`).
        public func older(than other: Stamp) -> Bool {
            InstalledCopy(url: URL(filePath: "/"), version: version, build: build, fromSource: false)
                .older(than: InstalledCopy(url: URL(filePath: "/"), version: other.version, build: other.build, fromSource: false))
        }
    }

    public enum Plan: Equatable, Sendable {
        /// Put this copy's recorder in place, then load it again.
        case install
        /// The recorder there is this copy's: nothing to copy.
        case keep
        /// The recorder there was installed by a newer Macintake: leave it, and say so.
        case keepNewer(Stamp)
    }

    /// What `this` copy does with the recorder `installed` there (nil: none, or no stamp beside it): `same` when its
    /// bytes are this copy's. `downgrade` (`make install DOWNGRADE=1`) lets an older copy replace a newer one's.
    public static func plan(installed: Stamp?, this: Stamp, same: Bool, downgrade: Bool = false) -> Plan {
        guard let installed else { return .install }
        if this.older(than: installed), !downgrade { return .keepNewer(installed) }
        return installed == this && same ? .keep : .install
    }

    /// Puts `recorder` (this copy's, inside its bundle) in place with its stamp: copied beside the old one, then
    /// renamed over it, so the path never holds half a recorder.
    public static func install(_ recorder: URL, stamp: Stamp, support: URL = Paths.support) throws {
        let manager = FileManager.default
        let folder = folder(support: support), target = executable(support: support)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appending(path: ".\(name).new")
        try? manager.removeItem(at: staged)
        try manager.copyItem(at: recorder, to: staged)
        guard rename(staged.path, target.path) == 0 else {
            try? manager.removeItem(at: staged)
            throw CocoaError(.fileWriteUnknown)
        }
        try Data(stamp.text.utf8).write(to: stampFile(support: support), options: .atomic)
    }

    /// The stamp beside the recorder there, if both are there.
    public static func installed(support: URL = Paths.support) -> Stamp? {
        guard FileManager.default.isExecutableFile(atPath: executable(support: support).path),
              let text = try? String(contentsOf: stampFile(support: support), encoding: .utf8) else { return nil }
        return Stamp(text)
    }
}
