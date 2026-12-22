// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmURLRewrite",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmURLRewrite", targets: ["BgmURLRewrite"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(name: "BgmURLRewrite", dependencies: ["BgmCore", "BgmLogger"]),
        .testTarget(name: "BgmURLRewriteTests", dependencies: ["BgmURLRewrite"]),
    ]
)
