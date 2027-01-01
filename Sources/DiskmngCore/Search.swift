import Foundation

/// 走査した結果から、名前でフォルダを探す
public enum FolderSearch {
    /// 大きい順に limit 件まで返す。minimum より小さいフォルダの中は見ない
    public static func find(_ text: String, in tree: DirNode, limit: Int = 12,
                            minimum: Int64 = 1_000_000) -> [(path: String, size: Int64)] {
        guard !text.isEmpty else { return [] }
        var found: [DirNode] = []
        tree.walk { node in
            guard node.size >= minimum, !Task.isCancelled else { return false }
            if node.parent != nil, node.name.range(of: text, options: .caseInsensitive) != nil { found.append(node) }
            return true
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map { ($0.path, $0.size) }
    }
}
