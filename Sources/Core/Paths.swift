import Foundation

/// Where Macintake keeps things, and the names it is known by.
public enum Paths {
    public static let identifier = "io.github.tbgihu.macintake"
    /// The recorder's launch agent label, also its plist's name in ~/Library/LaunchAgents.
    public static let recorder = "io.github.tbgihu.macintake.recorder"
    /// Posted (notify(3)) after every write, so an open window reads at once instead of polling.
    public static let recorded = "io.github.tbgihu.macintake.recorded"

    /// ~/Library/Application Support/Macintake. `MACINTAKE_DATA` overrides it (the tests).
    public static var support: URL {
        if let override = ProcessInfo.processInfo.environment["MACINTAKE_DATA"], !override.isEmpty {
            return URL(filePath: override, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "Macintake", directoryHint: .isDirectory)
    }

    public static var database: URL { support.appending(path: "Macintake.sqlite") }
}
