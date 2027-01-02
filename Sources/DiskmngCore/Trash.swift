import Darwin
import Foundation

/// フォルダの中身の要約。走査した後で増えたり書き換わったりしていないかを比べる
public struct Contents: Sendable, Hashable {
    public var files: Int
    public var modified: Int64

    public init(files: Int, modified: Int64) {
        self.files = files
        self.modified = modified
    }

    public init(_ node: DirNode) {
        self.init(files: node.files, modified: node.modified)
    }

    /// 走査と同じ数え方で、今の中身を調べる
    public static func read(_ path: String) -> Contents {
        var result = Contents(files: 0, modified: 0)
        var st = stat()
        guard lstat(path, &st) == 0 else { return result }
        func visit(_ folder: String) {
            for entry in Listing.entries(at: folder, device: st.st_dev) ?? [] {
                if entry.isDirectory {
                    if !entry.isDataless { visit(folder + "/" + entry.name) }
                } else {
                    result.files += 1
                    result.modified = max(result.modified, entry.modified)
                }
            }
        }
        visit(path)
        return result
    }
}

/// 削除する1項目。選んだ時点の実体を覚えておく
public struct CartItem: Sendable, Identifiable, Hashable {
    public var path: String
    public var size: Int64
    public var inode: UInt64
    public var isDirectory: Bool
    /// 走査した時の中身。フォルダでない場合は nil
    public var expected: Contents?
    public var id: String { path }

    public init?(path: String, size: Int64, expected: Contents? = nil) {
        var st = stat()
        // NUL を含むパスは途中で切れ、別の場所を指す
        guard !path.utf8.contains(0), lstat(path, &st) == 0 else { return nil }
        self.path = path
        self.size = size
        self.inode = st.st_ino
        self.isDirectory = st.st_mode & S_IFMT == S_IFDIR
        self.expected = isDirectory ? expected : nil
    }
}

/// ゴミ箱に入れた項目と、ゴミ箱の中での場所
public struct TrashedItem: Sendable, Hashable {
    public var item: CartItem
    public var location: URL
}

public struct RemovalResult: Sendable {
    public var removed: [CartItem] = []
    /// ゴミ箱に入れたもの。取り消しに使う
    public var trashed: [TrashedItem] = []
    public var failed: [(item: CartItem, reason: String)] = []
    /// 中身が走査した時から変わっていたので止めた項目。確認が取れたら expected を外して削除する
    public var changed: [CartItem] = []
    /// 読み込まれていて停止できなかったジョブの名前
    public var runningAgents: [String] = []
    /// 実行前後で実際に増えた空き容量
    public var freed: Int64 = 0

    public init() {}
}

public struct Trash: Sendable {
    public let rules: SafetyRules
    public let store: Store?
    /// 走査した結果。中に写真ライブラリがないかを、ディスクを読まずに調べるのに使う
    public let tree: DirNode?

    /// LaunchAgents のジョブを停止する。停止できなかった場合は false
    let stopAgent: @Sendable (String) -> Bool

    public init(rules: SafetyRules, store: Store?, tree: DirNode? = nil,
                stopAgent: @escaping @Sendable (String) -> Bool = { LaunchAgents.stop($0) }) {
        self.rules = rules
        self.store = store
        self.tree = tree
        self.stopAgent = stopAgent
    }

    /// 削除できない理由。削除してよければ nil
    public func refusal(_ path: String) -> String? {
        let verdict = rules.verdict(for: Paths.display(path))
        if verdict.level == .protected { return verdict.reason }
        // 途中のシンボリックリンクで別の場所を指していないか確かめる
        let parent = (path as NSString).deletingLastPathComponent
        if let real = realpath(parent, nil) {
            defer { free(real) }
            if Paths.display(String(cString: real)) != Paths.display(parent) {
                return "途中にリンクがあり、実際の場所が異なります"
            }
        }
        let scanned = tree?.node(at: path)
        if let scanned {
            var found = false
            scanned.walk { node in
                if node.name.hasSuffix(".photoslibrary") { found = true }
                return !found
            }
            if found { return "中に写真ライブラリがあります" }
        }
        // 走査した後に作られたものも見つける。走査済みのキャッシュは浅い所だけにし、ほかは全部の階層を調べる
        let depth = scanned != nil && verdict.level == .regenerable ? 3 : Int.max
        return containsPhotoLibrary(path, depth: depth) ? "中に写真ライブラリがあります" : nil
    }

    private func containsPhotoLibrary(_ path: String, depth: Int) -> Bool {
        guard depth > 0, let entries = Listing.entries(at: path) else { return false }
        return entries.contains { entry in
            entry.isDirectory && (entry.name.hasSuffix(".photoslibrary")
                || containsPhotoLibrary(path + "/" + entry.name, depth: depth - 1))
        }
    }

    /// progress には、処理を終えた数を渡す
    public func remove(_ items: [CartItem], permanently: Bool,
                       progress: (Int) -> Void = { _ in }) -> RemovalResult {
        var result = RemovalResult()
        let volume = items.first.map { ($0.path as NSString).deletingLastPathComponent }
        let before = volume.flatMap { VolumeInfo(path: $0)?.free }

        // 親から順に消し、親に含まれる項目は重ねて数えない
        for (index, item) in items.sorted(by: { $0.path.count < $1.path.count }).enumerated() {
            defer { progress(index + 1) }
            if result.removed.contains(where: { item.path.hasPrefix($0.path + "/") }) { continue }
            if let reason = refusal(item.path) {
                result.failed.append((item, reason))
                continue
            }
            guard let now = CartItem(path: item.path, size: item.size),
                  now.inode == item.inode, now.isDirectory == item.isDirectory else {
                result.failed.append((item, "走査した時から変わっています"))
                continue
            }
            if let expected = item.expected, Contents.read(item.path) != expected {
                result.changed.append(item)
                continue
            }
            // ファイルを消すと読めなくなるので、先に名前を控える
            let label = LaunchAgents.label(of: item.path)
            do {
                let url = URL(fileURLWithPath: item.path)
                if permanently {
                    try FileManager.default.removeItem(at: url)
                } else {
                    var location: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &location)
                    if let location { result.trashed.append(TrashedItem(item: item, location: location as URL)) }
                }
                result.removed.append(item)
                if let label, !stopAgent(label) { result.runningAgents.append(label) }
                try? store?.recordRemoval(path: item.path, size: item.size)
            } catch {
                result.failed.append((item, error.localizedDescription))
            }
        }
        if let volume, let before, let after = VolumeInfo(path: volume)?.free {
            result.freed = max(0, after - before)
        }
        return result
    }

    /// ゴミ箱に入れた項目を元の場所へ戻す。戻せなかったものを理由とともに返す
    public func restore(_ items: [TrashedItem]) -> [(item: TrashedItem, reason: String)] {
        var failed: [(item: TrashedItem, reason: String)] = []
        for entry in items {
            do {
                // 同じ名前のものが既にあれば失敗する。上書きはしない
                try FileManager.default.moveItem(at: entry.location, to: URL(fileURLWithPath: entry.item.path))
                try? store?.forgetRemoval(path: entry.item.path)
            } catch {
                failed.append((entry, error.localizedDescription))
            }
        }
        return failed
    }

    /// 削除で空く量の見積もり。APFS クローンの共有分は含めない
    public static func reclaimableSize(_ path: String) -> Int64 {
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }
        if st.st_mode & S_IFMT != S_IFDIR { return privateSize(path) }
        var total: Int64 = 0
        for entry in Listing.entries(at: path, device: st.st_dev) ?? [] {
            if entry.isDataless { continue }
            total += reclaimableSize(path + "/" + entry.name)
        }
        return total
    }

    private static func privateSize(_ path: String) -> Int64 {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buffer = [UInt8](repeating: 0, count: 12)
        let status = getattrlist(path, &list, &buffer, buffer.count,
                                 UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        if status == 0 {
            return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
        }
        var st = stat()
        return lstat(path, &st) == 0 ? Int64(st.st_blocks) * 512 : 0
    }
}
