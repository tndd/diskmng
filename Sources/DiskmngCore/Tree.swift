import Foundation

public struct BigFile: Sendable, Hashable {
    public var name: String
    public var size: Int64
    public var modified: Int64
}

/// ハードリンクされたファイル。同じ実体は木全体で1回だけ数えるので、他のファイルと分けて持つ
public struct LinkedFile: Sendable, Hashable {
    public var name: String
    public var inode: UInt64
    public var size: Int64
    public var modified: Int64
    public var recent: Bool
}

/// ある日に作られたファイルの合計。day は DayIndex の番号
public struct CreatedBytes: Sendable, Hashable {
    public var day: Int
    public var bytes: Int64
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
    /// ハードリンクでないファイルの inode。後からリンクが作られた時に、元のフォルダを探す
    public var inodes: [UInt64] = []
    /// 最近作られたファイルの、作成日ごとの合計(ハードリンクは含めない)。記録がない日の推定に使う
    public var created: [CreatedBytes] = []
    /// ハードリンク。ownSize と ownRecent には含めない
    public var links: [LinkedFile] = []
    /// links のうち、このフォルダで数えることにしたもの(aggregate で決める)
    public private(set) var countedLinks: [LinkedFile] = []
    /// このフォルダ直下のファイルの合計
    public var fileSize: Int64 { countedLinks.reduce(ownSize) { $0 + $1.size } }

    public var size: Int64 = 0
    public var files = 0
    /// 直近に作られたファイルの合計(初回の増加推定に使う)
    public var recent: Int64 = 0
    public var modified: Int64 = 0
    public var unreadableCount = 0

    /// 記録の中での行の番号。まだ保存していなければ 0
    var rowID: Int64 = 0
    /// 保存した後に、このフォルダ直下の値が変わったか
    var dirty = true
    /// この木を保存した時の記録の番号(ルートだけが持つ)。差分だけを書いてよいかの確認に使う
    var savedAs: Int64 = 0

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
        var seen = Set<UInt64>()
        aggregate(&seen)
    }

    private func aggregate(_ seen: inout Set<UInt64>) {
        countedLinks = links.filter { seen.insert($0.inode).inserted }
        size = fileSize
        files = ownFiles
        recent = countedLinks.reduce(ownRecent) { $0 + ($1.recent ? $1.size : 0) }
        modified = ownModified
        unreadableCount = unreadable ? 1 : 0
        for child in children {
            child.aggregate(&seen)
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
        node.links = links
        node.inodes = inodes
        node.created = created
        node.countedLinks = countedLinks
        node.size = size
        node.files = files
        node.recent = recent
        node.modified = modified
        node.unreadableCount = unreadableCount
        node.rowID = rowID
        node.dirty = dirty
        node.savedAs = savedAs
        node.children = children.map { $0.copy(parent: node) }
        return node
    }

    /// 深さ優先で全ノードを巡る。false を返すとその下は辿らない
    public func walk(_ visit: (DirNode) -> Bool) {
        guard visit(self) else { return }
        for child in children { child.walk(visit) }
    }

    /// パスも渡す walk。path は親を辿って組み立てるので、全ノードで使う時はこちらが速い
    public func walkPaths(_ visit: (DirNode, String) -> Bool) {
        func go(_ node: DirNode, _ path: String) {
            guard visit(node, path) else { return }
            let base = path.hasSuffix("/") ? path : path + "/"
            for child in node.children { go(child, base + child.name) }
        }
        go(self, path)
    }

    /// 消した項目を除いた新しい木を返す。走査し直さずに、削除の結果を画面へ反映するために使う。
    /// 木にない項目は無視する
    public func pruned(_ removed: [(path: String, size: Int64)]) -> DirNode {
        let tree = copy()
        // 対象がディスク全体の時、削除の記録にはデータボリュームの接頭辞がないことがある
        let prefix = tree.path == Paths.dataVolume ? Paths.dataVolume : ""
        var changed: [ObjectIdentifier: DirNode] = [:]
        for item in removed {
            let path = item.path.hasPrefix(prefix) ? item.path : prefix + item.path
            let name = (path as NSString).lastPathComponent
            guard let folder = tree.node(at: (path as NSString).deletingLastPathComponent) else { continue }
            if let index = folder.children.firstIndex(where: { $0.name == name }) {
                folder.children.remove(at: index)
                continue
            }
            changed[ObjectIdentifier(folder)] = folder
            folder.dirty = true
            if let index = folder.links.firstIndex(where: { $0.name == name }) {
                folder.links.remove(at: index)
                folder.ownFiles = max(0, folder.ownFiles - 1)
            } else if folder.ownFiles > 0 {
                var size = item.size
                if let index = folder.bigFiles.firstIndex(where: { $0.name == name }) {
                    size = folder.bigFiles.remove(at: index).size
                }
                folder.ownSize = max(0, folder.ownSize - size)
                folder.ownFiles -= 1
            }
        }
        // 一番新しいファイルを消した後に、更新日が残らないようにする。走査した後の変化は、ここでは取り込まない
        for folder in changed.values {
            guard let entries = Listing.entries(at: folder.path) else { continue }
            folder.ownModified = entries.filter { !$0.isDirectory && $0.modified <= folder.ownModified }
                .map(\.modified).max() ?? 0
        }
        tree.aggregate()
        return tree
    }
}
