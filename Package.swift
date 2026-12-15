// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ImmiBridgeSchedulerTests",
    platforms: [.macOS(.v12)],
    targets: [
        .target(name: "SchedulerTestSupport", path: "tests/SchedulerSupport"),
        .target(name: "SchedulerUnderTest", dependencies: ["SchedulerTestSupport"],
                path: "ImmiBridge/ImmiBridge/UI", sources: ["BackupScheduler.swift"]),
        .testTarget(name: "SchedulerTests", dependencies: ["SchedulerUnderTest", "SchedulerTestSupport"],
                    path: "tests/SchedulerTests")
    ]
)
