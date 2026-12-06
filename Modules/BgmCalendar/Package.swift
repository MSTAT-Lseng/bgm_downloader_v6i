// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BgmCalendar",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BgmCalendar", targets: ["BgmCalendar"]),
    ],
    dependencies: [
        .package(path: "../BgmCore")
    ],
    targets: [
        .target(name: "BgmCalendar", dependencies: ["BgmCore"]),
        .testTarget(name: "BgmCalendarTests", dependencies: ["BgmCalendar"]),
    ]
)
