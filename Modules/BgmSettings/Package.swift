// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSettings",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSettings", targets: ["BgmSettings"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmSettings", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmSettingsTests", dependencies: ["BgmSettings"]),
    ]
)
