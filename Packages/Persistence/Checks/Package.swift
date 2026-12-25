// swift-tools-version: 6.0
// Kills real processes, which an iPhone does not allow. For Linux and Mac only, and not part of the app.
import PackageDescription

let package = Package(
    name: "Checks",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Persistence", path: ".."), .package(path: "../../Core")],
    targets: [
        .executableTarget(name: "kill-check", dependencies: [
            "Persistence", .product(name: "Domain", package: "Core"), .product(name: "Application", package: "Core")
        ])
    ]
)
