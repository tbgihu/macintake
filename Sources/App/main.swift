import AppKit
import SwiftUI

// Macintake shows what this Mac uses: how much energy, from the battery or the power adapter, by hour, day, month
// and year. The recorder (Contents/MacOS/MacintakeRecorder, a login item) records in the background; this app
// only reads.
//
//   Macintake                    the app
//   Macintake --icon <dir>       writes the app icon as an .iconset (build.sh)
//   Macintake --register         installs the recorder's launch agent, or loads it again for a new build (install.sh,
//                                update.sh)
//   Macintake --uninstall        removes the recorder's launch agent; reports each step (uninstall.sh)

let arguments = CommandLine.arguments
if arguments.count > 2, arguments[1] == "--icon" {
    MainActor.assumeIsolated { Icon.write(to: URL(filePath: arguments[2])) }
    exit(0)
}
if arguments.count > 1, arguments[1] == "--register" {
    if case .failure(let failure) = Recording.install(restart: true) {
        print("  could not start the recorder: \(failure.description)")
        exit(1)
    }
    exit(0)
}
if arguments.count > 1, arguments[1] == "--uninstall" {
    Task { @MainActor in exit(await Uninstall.run() ? 0 : 1) }
    dispatchMain()
}

#if DEBUG
if arguments.count > 2, arguments[1] == "--snapshot" {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Snapshot.run(arguments)
    }
    exit(0)
}
#endif

MacintakeApp.main()
