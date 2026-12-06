// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmFavorite",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmFavorite", targets: ["BgmFavorite"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmFavorite", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmFavoriteTests", dependencies: ["BgmFavorite"]),
    ]
)
