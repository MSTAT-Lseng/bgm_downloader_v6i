// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSourceParser",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSourceParser", targets: ["BgmSourceParser"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.7.0"),
    ],
    targets: [
        .target(
            name: "BgmSourceParser",
            dependencies: [
                "BgmCore",
                "BgmLogger",
                "SwiftSoup",
            ]
        ),
        .testTarget(
            name: "BgmSourceParserTests",
            dependencies: ["BgmSourceParser"]
        ),
    ]
)
