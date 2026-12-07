// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSubjectDetail",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSubjectDetail", targets: ["BgmSubjectDetail"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmSubjectDetail", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmSubjectDetailTests", dependencies: ["BgmSubjectDetail"]),
    ]
)
