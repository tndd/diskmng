import DiskmngCore
import Foundation

// 計測と確認用のコマンド
//   diskmng-cli scan <path>            走査して合計と所要時間を表示
//   diskmng-cli refresh <path> <dir>   記録先 <dir> を使って差分更新
let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: diskmng-cli scan <path> | refresh <path> <store-dir>")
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
default:
    exit(2)
}
