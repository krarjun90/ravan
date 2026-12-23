// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ravan",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RavanCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "ravan", dependencies: ["RavanCore"]),
        .executableTarget(name: "RavanApp", dependencies: ["RavanCore"]),
        .testTarget(name: "RavanCoreTests", dependencies: ["RavanCore"]),
        .testTarget(name: "RavanAppTests", dependencies: ["RavanApp"])
    ]
)
