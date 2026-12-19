// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Overdrive",
    platforms: [.macOS(.v14)],
    targets: [
        // The trackpad gesture engine: plain Swift with no AppKit, so it can be unit-tested anywhere.
        .target(
            name: "EdgeGestures",
            path: "Sources/EdgeGestures"
        ),
        .executableTarget(
            name: "Overdrive",
            dependencies: ["EdgeGestures"],
            path: "Sources/Overdrive"
        ),
        .testTarget(
            name: "EdgeGesturesTests",
            dependencies: ["EdgeGestures"],
            path: "Tests/EdgeGesturesTests"
        ),
    ]
)
