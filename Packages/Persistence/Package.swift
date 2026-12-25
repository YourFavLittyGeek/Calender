// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Persistence",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "Persistence", targets: ["Persistence"])
    ],
    dependencies: [
        .package(path: "../Core"),
        // The only outside code in the app. Exactly the version that was evaluated.
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1")
    ],
    targets: [
        .target(
            name: "Persistence",
            dependencies: [
                .product(name: "Domain", package: "Core"),
                .product(name: "Application", package: "Core"),
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .testTarget(
            name: "PersistenceTests",
            dependencies: [
                "Persistence",
                .product(name: "Domain", package: "Core"),
                .product(name: "RecurrenceEngine", package: "Core"),
                .product(name: "SchedulingEngine", package: "Core"),
                .product(name: "Application", package: "Core"),
                .product(name: "InMemoryStore", package: "Core"),
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        )
    ]
)
