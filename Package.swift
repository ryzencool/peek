// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Peek",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "PeekKit", path: "app/Sources/PeekKit",
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .executableTarget(name: "Peek", dependencies: ["PeekKit"], path: "app/Sources/Peek"),
        // Runs the whole of it, off screen: scripts/e2e.sh.
        .executableTarget(
            name: "PeekE2E", dependencies: ["PeekKit"], path: "app/E2E", exclude: ["toy"],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(
            name: "PeekKitTests", dependencies: ["PeekKit"], path: "app/Tests",
            swiftSettings: [.defaultIsolation(MainActor.self)]),
    ])
