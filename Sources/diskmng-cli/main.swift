import DiskmngCore
import Foundation

// 計測と確認用のコマンド
//   diskmng-cli scan <path>            走査して合計と所要時間を表示
//   diskmng-cli refresh <path> <dir>   記録先 <dir> を使って差分更新
//   diskmng-cli unknown <path> [dir]   大きいのに安全度が「不明」の場所を出す。
//                                      dir の記録があればそれを読み、なければ走査する(何も変更しない)
let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: diskmng-cli scan <path> | refresh <path> <store-dir> | unknown <path> [store-dir]")
    exit(2)
}
let root = URL(fileURLWithPath: arguments[2]).resolvingSymlinksInPath().path
let formatter = ByteCountFormatter()
formatter.countStyle = .file

switch arguments[1] {
case "scan":
    Listing.disableMaterialization()
    guard let scanner = DiskScanner(root: root) else { exit(1) }
    let tree = DirNode(name: root)
    let start = Date()
    scanner.scan(tree)
    print(String(format: "%.2f 秒 / %d ファイル / %@ (%lld bytes) / 未計測フォルダ %d",
                 Date().timeIntervalSince(start), tree.files,
                 formatter.string(fromByteCount: tree.size), tree.size, tree.unreadableCount))
case "refresh" where arguments.count >= 4:
    let engine = Engine(store: try Store(directory: URL(fileURLWithPath: arguments[3])))
    let loadStart = Date()
    let previous = engine.previous(root: root)
    print(String(format: "前回の読み込み %.2f 秒", Date().timeIntervalSince(loadStart)))
    guard let result = try engine.refresh(root: root, previous: previous) else { exit(1) }
    print(String(format: "%@ %.2f 秒 / %d ファイル / %@", "\(result.mode)", result.duration,
                 result.tree.files, formatter.string(fromByteCount: result.tree.size)))
case "unknown":
    Listing.disableMaterialization()
    // 記録を開くと移行で書き換わることがあるので、写しを読む
    var tree: DirNode?
    if arguments.count >= 4 {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("diskmng-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in ["diskmng.sqlite", "diskmng.sqlite-wal"] {
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: arguments[3]).appendingPathComponent(name),
                                              to: copy.appendingPathComponent(name))
        }
        tree = try Store(directory: copy).loadTree(root: root)
    }
    if tree == nil {
        guard let scanner = DiskScanner(root: root) else { exit(1) }
        let node = DirNode(name: root)
        scanner.scan(node)
        tree = node
    }
    guard let tree else { exit(1) }
    let rules = SafetyRules()
    let minimum: Int64 = 500_000_000
    func line(_ size: Int64, _ path: String) {
        print(formatter.string(fromByteCount: size).padding(toLength: 11, withPad: " ", startingAt: 0)
              + Paths.short(path))
    }
    // 中の大きい項目が全体の大半を占めるフォルダは、中を出す
    tree.walkPaths { node, path in
        guard node.size >= minimum else { return false }
        guard rules.verdict(for: Paths.display(path)).level != .regenerable else { return false }
        let unknown = rules.verdict(for: Paths.display(path)).level == .unknown
        if unknown { line(node.size, path) }
        for file in node.bigFiles where file.size >= minimum {
            if rules.verdict(for: Paths.display(path + "/" + file.name)).level == .unknown {
                line(file.size, path + "/" + file.name)
            }
        }
        return true
    }
default:
    exit(2)
}
