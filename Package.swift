// swift-tools-version: 6.2
// Only for `make test`: the app itself is built by scripts/build.sh. MacintakeCore is the app's pure logic
// (Sources/Core), compiled into the app and the recorder directly and tested here on its own.
import PackageDescription

let package = Package(
    name: "Macintake",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "MacintakeCore", path: "Sources", exclude: ["App", "Recorder"], sources: ["Core"]),
        .testTarget(name: "MacintakeTests", dependencies: ["MacintakeCore"], path: "Tests/MacintakeTests"),
    ]
)
