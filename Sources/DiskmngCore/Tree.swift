import Foundation

public struct BigFile: Sendable, Hashable {
    public var name: String
    public var size: Int64
    public var modified: Int64
}

/// ディレクトリ1つ分の集計。ファイルは大きいものだけを保持し、残りは必要になった時に読む。
/// 書き換えるのは走査中だけで、画面に渡した後は変更しない。
public final class DirNode: @unchecked Sendable {
    /// ルートだけは絶対パス、それ以外はフォルダ名
    public let name: String
    public private(set) weak var parent: DirNode?
    public var children: [DirNode] = []

    public var ownSize: Int64 = 0
    public var ownFiles = 0
    public var ownRecent: Int64 = 0
    public var ownModified: Int64 = 0
    public var unreadable = false
    public var bigFiles: [BigFile] = []

    public var size: Int64 = 0
    public var files = 0
    /// 直近に作られたファイルの合計(初回の増加推定に使う)
    public var recent: Int64 = 0
    public var modified: Int64 = 0
    public var unreadableCount = 0

    public init(name: String, parent: DirNode? = nil) {
        self.name = name
        self.parent = parent
    }

    public var path: String {
        guard let parent else { return name }
        let base = parent.path
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    public func child(named name: String) -> DirNode? { children.first { $0.name == name } }

    /// このノードを起点に、絶対パスに対応するノードを探す
    public func node(at target: String) -> DirNode? {
        let base = path
        if target == base { return self }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard target.hasPrefix(prefix) else { return nil }
        var current = self
        for part in target.dropFirst(prefix.count).split(separator: "/") {
            guard let next = current.child(named: String(part)) else { return nil }
            current = next
        }
        return current
    }

    /// 子の合計を積み上げ直す
    public func aggregate() {
        size = ownSize
        files = ownFiles
        recent = ownRecent
        modified = ownModified
        unreadableCount = unreadable ? 1 : 0
        for child in children {
            child.aggregate()
            size += child.size
            files += child.files
            recent += child.recent
            modified = max(modified, child.modified)
            unreadableCount += child.unreadableCount
        }
    }

    public func copy(parent: DirNode? = nil) -> DirNode {
        let node = DirNode(name: name, parent: parent)
        node.ownSize = ownSize
        node.ownFiles = ownFiles
        node.ownRecent = ownRecent
        node.ownModified = ownModified
        node.unreadable = unreadable
        node.bigFiles = bigFiles
        node.size = size
        node.files = files
        node.recent = recent
        node.modified = modified
        node.unreadableCount = unreadableCount
        node.children = children.map { $0.copy(parent: node) }
        return node
    }

    /// 深さ優先で全ノードを巡る。false を返すとその下は辿らない
    public func walk(_ visit: (DirNode) -> Bool) {
        guard visit(self) else { return }
        for child in children { child.walk(visit) }
    }
}
