// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmComments",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmComments", targets: ["BgmComments"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(name: "BgmComments", dependencies: ["BgmCore", "BgmLogger"]),
        .testTarget(name: "BgmCommentsTests", dependencies: ["BgmComments"]),
    ]
)
