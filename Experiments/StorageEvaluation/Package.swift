// swift-tools-version: 6.0
// Throwaway evaluation code. Not part of the app, and never merged to main.
import PackageDescription

let package = Package(
    name: "StorageEvaluation",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../Packages/Core"),
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1")
    ],
    targets: [
        .target(name: "EvalSupport", dependencies: [
            .product(name: "Domain", package: "Core"), .product(name: "RecurrenceEngine", package: "Core")
        ]),
        .target(name: "GRDBCandidate", dependencies: ["EvalSupport", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "SwiftDataCandidate", dependencies: ["EvalSupport"]),
        .executableTarget(name: "storage-eval", dependencies: [
            "EvalSupport", "GRDBCandidate", "SwiftDataCandidate", .product(name: "GRDB", package: "GRDB.swift")
        ])
    ],
    swiftLanguageModes: [.v5]
)
