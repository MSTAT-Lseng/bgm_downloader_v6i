// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmImportExport",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmImportExport", targets: ["BgmImportExport"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
        .package(path: "../BgmFavorite"),
        .package(path: "../BgmSourceModule"),
        .package(path: "../BgmSourceParser"),
        .package(path: "../BgmURLRewrite"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.19"),
    ],
    targets: [
        .target(
            name: "BgmImportExport",
            dependencies: [
                "BgmCore",
                "BgmLogger",
                "BgmFavorite",
                "BgmSourceModule",
                "BgmURLRewrite",
                "ZIPFoundation",
            ]
        ),
        .testTarget(
            name: "BgmImportExportTests",
            dependencies: [
                "BgmCore",
                "BgmImportExport",
                "BgmFavorite",
                "BgmSourceParser",
                "BgmSourceModule",
                "BgmURLRewrite",
            ]
        ),
    ]
)
