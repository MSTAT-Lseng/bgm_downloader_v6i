// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmLogger",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmLogger", targets: ["BgmLogger"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmLogger", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmLoggerTests", dependencies: ["BgmLogger"]),
    ]
)
