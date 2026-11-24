import AppKit
import SwiftUI

// Macintake shows what this Mac uses: how much energy, from the battery or the power adapter, by hour, day, month
// and year. The recorder (a launch agent, run from ~/Library/Application Support/Macintake/Recorder) records in the
// background; this app only reads.
//
//   Macintake                    the app
//   Macintake --icon <dir>       writes the app icon as an .iconset (build.sh)
//   Macintake --register [--downgrade]
//                                puts this build's recorder in its place outside the app (unless a newer Macintake's
//                                is there, or with --downgrade) and installs its launch agent, or loads it again
//                                (install.sh, update.sh)
//   Macintake --retire           stops this copy's recorder and unregisters any login item of its, for another copy
//                                to take over; prints `on` when that was on (SingleCopy, install.sh)
//   Macintake --adopt            registers this copy's login item, in place of the one retired
//   Macintake --uninstall        removes the recorder's launch agent; reports each step (uninstall.sh)

let arguments = CommandLine.arguments
if arguments.count > 2, arguments[1] == "--icon" {
    MainActor.assumeIsolated { Icon.write(to: URL(filePath: arguments[2])) }
    exit(0)
}
if arguments.count > 1, arguments[1] == "--register" {
    if case .failure(let failure) = Recording.install(restart: true, downgrade: arguments.contains("--downgrade")) {
        print("  could not start the recorder: \(failure.description)")
        exit(1)
    }
    exit(0)
}
if arguments.count > 1, arguments[1] == "--retire" {
    Task { print(await SingleCopy.retire() ? "on" : "off"); exit(0) }
    dispatchMain()
}
if arguments.count > 1, arguments[1] == "--adopt" {
    exit(SingleCopy.adopt() ? 0 : 1)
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

// One kind at a time: a release opened where a build from source is installed asks first, and either quits the build
// from source or quits itself (SingleCopy.checkSwitch), so the two never run together.
MainActor.assumeIsolated { SingleCopy.checkSwitch() }

// One Macintake at a time: opening another copy brings the running one forward instead. Then, before anything
// starts, one installed copy (SingleCopy).
if !Instance.claim() {
    Instance.activateRunning()
    exit(0)
}
MainActor.assumeIsolated {
    _ = NSApplication.shared
    SingleCopy.resolve()
}

MacintakeApp.main()
