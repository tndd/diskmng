// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "diskmng",
    platforms: [.macOS("15.8")],
    targets: [
        .target(name: "DiskmngCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Diskmng", dependencies: ["DiskmngCore"]),
        .executableTarget(name: "diskmng-cli", dependencies: ["DiskmngCore"]),
        .testTarget(name: "DiskmngCoreTests", dependencies: ["DiskmngCore"]),
    ]
)
