// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmSubjectDetail",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmSubjectDetail", targets: ["BgmSubjectDetail"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(name: "BgmSubjectDetail", dependencies: ["BgmCore", "BgmLogger"]),
        .testTarget(name: "BgmSubjectDetailTests", dependencies: ["BgmSubjectDetail"]),
    ]
)
