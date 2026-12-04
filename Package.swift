// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sleepless",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Sleepless", targets: ["Sleepless"]),
        .library(name: "SleeplessCore", targets: ["SleeplessCore"]),
    ],
    targets: [
        .target(name: "SleeplessCore"),
        .executableTarget(name: "Sleepless", dependencies: ["SleeplessCore"]),
        .testTarget(name: "SleeplessCoreTests", dependencies: ["SleeplessCore"]),
    ]
)
