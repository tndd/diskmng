import Foundation

/// 大きさと増減を並べて見る「銘柄」。互いに重ならないフォルダか、大きいファイル
public struct Holding: Sendable, Identifiable {
    public var path: String
    public var title: String
    public var size: Int64
    public var modified: Int64
    public var isFile: Bool
    /// 記録された大きさの移り変わり。最後は今の値
    public var history: [(time: Date, size: Int64)] = []
    /// 比べる時点の大きさ
    public var base: Int64 = 0
    public var id: String { path }
    public var change: Int64 { size - base }
    /// 増減の割合。比べる時点になかったものは nil
    public var ratio: Double? { base > 0 ? Double(change) / Double(base) : nil }

    /// 中を分けると、かえって何か分からなくなるフォルダ
    private static let whole = [".app", ".framework", ".photoslibrary", ".avd", ".git", ".sparsebundle", ".xcodeproj"]

    /// 全体の中で目立つ大きさのものを、ファイルに近い単位まで分けていく。大きい順に count 個まで返す
    public static func pick(_ tree: DirNode, rules: SafetyRules, count: Int = 42,
                            minimum: Int64 = 300_000_000) -> [Holding] {
        let visible = max(minimum, tree.size / 100)
        var open: [DirNode] = [tree], done: [Holding] = []
        while let node = open.popLast() {
            if node.size >= visible, let parts = split(node, rules: rules, minimum: minimum) {
                open += parts.folders
                done += parts.files
            } else if node.size >= minimum {
                let path = node.path
                done.append(Holding(path: path, title: Paths.label(path), size: node.size, modified: node.modified,
                                    isFile: false))
            }
        }
        return Array(done.sorted { ($0.size, $1.path) > ($1.size, $0.path) }.prefix(count))
    }

    /// 中身の半分以上を大きいフォルダかファイルで説明できる時だけ分ける
    private static func split(_ node: DirNode, rules: SafetyRules,
                              minimum: Int64) -> (folders: [DirNode], files: [Holding])? {
        if whole.contains(where: { node.name.hasSuffix($0) }) { return nil }
        let path = node.path
        if rules.developerArtifact(Paths.display(path))?.level == .regenerable { return nil }
        let folders = node.children.filter { $0.size >= minimum }
        // 分割されたファイルは、フォルダのまま1つとして扱う
        let files = node.bigFiles.filter { $0.size >= minimum && $0.name.firstMatch(of: /-\d{5}-of-\d{5}\./) == nil }
        // ファイル1つがほとんどを占めるフォルダは、フォルダのほうが何か分かりやすく、記録も揃っている
        if folders.isEmpty && files.count < 2 { return nil }
        let explained = folders.reduce(0) { $0 + $1.size } + files.reduce(0) { $0 + $1.size }
        guard explained * 2 >= node.size else { return nil }
        let base = path.hasSuffix("/") ? path : path + "/"
        return (folders, files.map {
            Holding(path: base + $0.name, title: $0.name, size: $0.size, modified: $0.modified, isFile: true)
        })
    }

    /// 記録と比べて、増減と移り変わりを埋める。since より前の最後の記録と比べる
    public static func compare(_ holdings: [Holding], store: Store, root: String,
                               window: TimeInterval = 7 * 86_400) throws -> (holdings: [Holding], since: Date?) {
        let snapshots = try store.snapshots(root: root)
        guard let first = snapshots.first, let last = snapshots.last,
              let start = snapshots.first(where: { last.time.timeIntervalSince($0.time) <= window }),
              start.id != last.id else {
            return (holdings.map { var item = $0; item.base = item.size; return item }, nil)
        }
        let histories = try store.histories(root: root, paths: Set(holdings.map(\.path)))
        return (holdings.map { holding in
            var item = holding
            let entries = histories[item.path] ?? []
            if let before = entries.last(where: { $0.time <= start.time }) {
                item.base = before.size
            } else if entries.isEmpty || Double(item.modified) < start.time.timeIntervalSince1970
                        || item.isFile && entries.first!.time > first.time && entries.first!.size == item.size {
                // 記録を始める前からあったもの。増減は分からないので、変わっていないとみなす
                item.base = item.size
            }
            let known = entries.filter { $0.time >= start.time }
            item.history = [(start.time, item.base)] + known + [(max(last.time, known.last?.time ?? last.time), item.size)]
            return item
        }, start.time)
    }
}
