// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSourceModule",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSourceModule", targets: ["BgmSourceModule"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
        .package(path: "../BgmSourceParser"),
    ],
    targets: [
        .target(
            name: "BgmSourceModule",
            dependencies: [
                "BgmCore",
                "BgmLogger",
                "BgmSourceParser",
            ]
        ),
        .testTarget(
            name: "BgmSourceModuleTests",
            dependencies: [
                "BgmSourceModule",
                "BgmSourceParser",
            ]
        ),
    ]
)
