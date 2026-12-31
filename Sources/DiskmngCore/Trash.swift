import Darwin
import Foundation

/// 回収かごの1項目。追加した時点の実体を覚えておく
public struct CartItem: Sendable, Identifiable, Hashable {
    public var path: String
    public var size: Int64
    public var inode: UInt64
    public var isDirectory: Bool
    public var id: String { path }

    public init?(path: String, size: Int64) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        self.path = path
        self.size = size
        self.inode = st.st_ino
        self.isDirectory = st.st_mode & S_IFMT == S_IFDIR
    }
}

public struct RemovalResult: Sendable {
    public var removed: [CartItem] = []
    public var failed: [(item: CartItem, reason: String)] = []
    /// 実行前後で実際に増えた空き容量
    public var freed: Int64 = 0

    public init() {}
}

public struct Trash: Sendable {
    public let rules: SafetyRules
    public let store: Store?

    public init(rules: SafetyRules, store: Store?) {
        self.rules = rules
        self.store = store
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
        if containsPhotoLibrary(path, depth: 3) { return "中に写真ライブラリがあります" }
        return nil
    }

    private func containsPhotoLibrary(_ path: String, depth: Int) -> Bool {
        guard depth > 0, let entries = Listing.entries(at: path) else { return false }
        return entries.contains { entry in
            entry.isDirectory && (entry.name.hasSuffix(".photoslibrary")
                || containsPhotoLibrary(path + "/" + entry.name, depth: depth - 1))
        }
    }

    public func remove(_ items: [CartItem], permanently: Bool) -> RemovalResult {
        var result = RemovalResult()
        let volume = items.first.map { ($0.path as NSString).deletingLastPathComponent }
        let before = volume.flatMap { VolumeInfo(path: $0)?.free }

        // 親から順に消し、親に含まれる項目は重ねて数えない
        for item in items.sorted(by: { $0.path.count < $1.path.count }) {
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
            do {
                let url = URL(fileURLWithPath: item.path)
                if permanently {
                    try FileManager.default.removeItem(at: url)
                } else {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }
                result.removed.append(item)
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
