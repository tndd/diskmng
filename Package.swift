// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "diskmng",
    platforms: [.macOS("15.8")],
    targets: [
        .target(name: "DiskmngCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        // SwiftUI は描画用の別スレッドから画面の組み立てを呼ぶことがあり、Swift 6 の実行時の
        // アクター確認がそこでアプリを強制終了させる。コンパイル時の確認は残し、実行時の確認だけ外す
        .target(name: "DiskmngUI", dependencies: ["DiskmngCore"],
                swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-dynamic-actor-isolation"])]),
        .executableTarget(name: "Diskmng", dependencies: ["DiskmngUI"]),
        .executableTarget(name: "diskmng-cli", dependencies: ["DiskmngCore"]),
        // Command Line Tools には Testing の重ね合わせモジュールがないので、テストだけ無効にする
        .testTarget(name: "DiskmngCoreTests", dependencies: ["DiskmngCore"],
                    swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])]),
        .testTarget(name: "DiskmngUITests", dependencies: ["DiskmngUI"],
                    swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])]),
    ]
)
