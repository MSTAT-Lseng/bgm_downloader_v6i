// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmDownload",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmDownload", targets: ["BgmDownload"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(
            name: "BgmDownload",
            dependencies: [
                "BgmCore",
                "BgmLogger",
            ]
        ),
        .testTarget(
            name: "BgmDownloadTests",
            dependencies: [
                "BgmDownload",
                "BgmCore",
            ]
        ),
    ]
)
