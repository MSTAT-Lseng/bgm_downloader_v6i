// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSearch",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSearch", targets: ["BgmSearch"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(name: "BgmSearch", dependencies: ["BgmCore", "BgmLogger"]),
        .testTarget(name: "BgmSearchTests", dependencies: ["BgmSearch"]),
    ]
)
