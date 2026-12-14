// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmComments",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmComments", targets: ["BgmComments"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmComments", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmCommentsTests", dependencies: ["BgmComments"]),
    ]
)
