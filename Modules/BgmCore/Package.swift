// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmCore",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmCore", targets: ["BgmCore"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "BgmCore", dependencies: []),
        .testTarget(name: "BgmCoreTests", dependencies: ["BgmCore"]),
    ]
)
