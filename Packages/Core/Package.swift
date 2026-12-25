// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "RecurrenceEngine", targets: ["RecurrenceEngine"]),
        .library(name: "SchedulingEngine", targets: ["SchedulingEngine"]),
        .library(name: "Application", targets: ["Application"])
    ],
    targets: [
        .target(
            name: "Domain",
            dependencies: []
        ),
        .target(
            name: "RecurrenceEngine",
            dependencies: ["Domain"]
        ),
        .target(
            name: "SchedulingEngine",
            dependencies: ["Domain"]
        ),
        .target(
            name: "Application",
            dependencies: ["Domain", "RecurrenceEngine", "SchedulingEngine"]
        ),
        .testTarget(
            name: "DomainTests",
            dependencies: ["Domain"]
        ),
        .testTarget(
            name: "RecurrenceEngineTests",
            dependencies: ["Domain", "RecurrenceEngine"]
        ),
        .testTarget(
            name: "SchedulingEngineTests",
            dependencies: ["Domain", "RecurrenceEngine", "SchedulingEngine"]
        )
    ]
)
