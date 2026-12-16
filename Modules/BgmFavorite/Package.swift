// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmFavorite",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmFavorite", targets: ["BgmFavorite"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(name: "BgmFavorite", dependencies: ["BgmCore", "BgmLogger"]),
        .testTarget(name: "BgmFavoriteTests", dependencies: ["BgmFavorite"]),
    ]
)
