// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmOnboarding",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmOnboarding", targets: ["BgmOnboarding"]),
    ],
    dependencies: [
        .package(path: "../BgmCore"),
        .package(path: "../BgmLogger"),
    ],
    targets: [
        .target(
            name: "BgmOnboarding",
            dependencies: ["BgmCore", "BgmLogger"],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "BgmOnboardingTests",
            dependencies: ["BgmOnboarding"]
        ),
    ]
)
