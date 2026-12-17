// swift-tools-version:5.9
// HockeyCore: platform-independent simulation core for Neon Slapshot (air hockey).
// Puck physics, mallet movement, match rules and the CPU opponent. It has no
// dependency on SceneKit or UIKit, so it can be unit tested on any platform.
import PackageDescription

let package = Package(
    name: "HockeyCore",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "HockeyCore", targets: ["HockeyCore"])
    ],
    targets: [
        .target(name: "HockeyCore", path: "Sources/HockeyCore"),
        .testTarget(name: "HockeyCoreTests", dependencies: ["HockeyCore"], path: "Tests/HockeyCoreTests")
    ]
)
