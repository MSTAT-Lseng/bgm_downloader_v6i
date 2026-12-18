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
        .package(url: "https://github.com/debugly/fsplayer-spm.git", exact: "1.1.5-beta-5"),
    ],
    targets: [
        .target(
            name: "SourcePlayerBridge",
            dependencies: [.product(name: "FSPlayer", package: "fsplayer-spm")],
            path: "Vendor/SourcePlayerBridge",
            publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("AVFoundation"), .linkedFramework("MediaPlayer")]
        ),
        .target(
            name: "BgmSourceModule",
            dependencies: [
                "BgmCore",
                "BgmLogger",
                "BgmSourceParser",
                "SourcePlayerBridge",
            ],
            resources: [
                .process("Resources"),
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
