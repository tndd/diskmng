// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "diskmng",
    platforms: [.macOS("15.8")],
    targets: [
        .target(name: "DiskmngCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DiskmngUI", dependencies: ["DiskmngCore"]),
        .executableTarget(name: "Diskmng", dependencies: ["DiskmngUI"]),
        .executableTarget(name: "diskmng-cli", dependencies: ["DiskmngCore"]),
        // Command Line Tools には Testing の重ね合わせモジュールがないので、テストだけ無効にする
        .testTarget(name: "DiskmngCoreTests", dependencies: ["DiskmngCore"],
                    swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])]),
        .testTarget(name: "DiskmngUITests", dependencies: ["DiskmngUI"],
                    swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])]),
    ]
)
