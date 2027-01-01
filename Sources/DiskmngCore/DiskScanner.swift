import Darwin
import Foundation
import IOKit.ps

/// 走査の途中経過。全体を走査する時は、浅い階層のフォルダごとの内訳も持つ
public struct ScanProgress: Sendable {
    public struct Bucket: Sendable, Hashable {
        public var name: String
        /// 親の番号。必ず自分より小さい。一番上の階層では nil
        public var parent: Int?
        public var depth: Int
        /// 子の内訳に入らない分だけの大きさ
        public var size: Int64
    }
    public var files: Int
    public var size: Int64
    public var buckets: [Bucket]
    /// 一部の読み直しではなく、対象の全体を走査している
    public var isWhole: Bool
    /// 今読んでいるフォルダ
    public var folder: String?

    /// 内訳を分ける深さ。「Users > 名前 > その中」が見えるようにする
    static let depth = 3
}

public struct ScanOptions: Sendable {
    public var threads: Int
    public var bigFileThreshold: Int64 = 50_000_000
    public var recentWindow: Int64 = 7 * 86_400

    public init(threads: Int = ScanOptions.recommendedThreads()) { self.threads = threads }

    /// バッテリー駆動中と低電力モードでは並列数を下げる
    public static func recommendedThreads() -> Int {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return 2 }
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let source = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        if source == kIOPSBatteryPowerValue { return max(2, cores / 2) }
        return max(2, cores)
    }
}

public final class DiskScanner: @unchecked Sendable {
    private let options: ScanOptions
    private let device: Int32
    private let days = DayIndex()
    private let now = Int64(Date().timeIntervalSince1970)

    private let condition = NSCondition()
    private var queue: [(DirNode, Int)] = []
    private var busy = 0
    private var cancelled = false

    private let lock = NSLock()
    private var links = Set<UInt64>()
    private var totalFiles = 0
    private var totalSize: Int64 = 0
    private var buckets: [ScanProgress.Bucket] = []
    private var isWhole = false
    private var reading: DirNode?

    public init?(root: String, options: ScanOptions = ScanOptions()) {
        var st = stat()
        guard stat(root, &st) == 0 else { return nil }
        self.device = st.st_dev
        self.options = options
    }

    public func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }

    public var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return cancelled
    }

    public var progress: ScanProgress {
        lock.lock()
        defer { lock.unlock() }
        return ScanProgress(files: totalFiles, size: totalSize, buckets: buckets, isWhole: isWhole,
                            folder: reading?.path)
    }

    /// 子を内訳に足して、走査の待ち行列に入れる形にする。深い階層は親の内訳に含める
    private func divide(_ children: [DirNode], parent: Int?) -> [(DirNode, Int)] {
        lock.lock()
        defer { lock.unlock() }
        let depth = parent.map { buckets[$0].depth + 1 } ?? 0
        if let parent, !isWhole || depth >= ScanProgress.depth { return children.map { ($0, parent) } }
        return children.map {
            buckets.append(.init(name: $0.name, parent: parent, depth: depth, size: 0))
            return ($0, buckets.count - 1)
        }
    }

    /// node 以下を丸ごと走査する。呼び出したスレッドは完了まで待つ
    public func scan(_ node: DirNode) {
        lock.lock()
        isWhole = node.parent == nil
        lock.unlock()
        let found = divide(read(node), parent: nil)

        condition.lock()
        queue = found
        condition.unlock()

        let group = DispatchGroup()
        for _ in 0..<options.threads {
            group.enter()
            let thread = Thread {
                self.work()
                group.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        group.wait()
        node.aggregate()
    }

    private func work() {
        while true {
            condition.lock()
            while queue.isEmpty && busy > 0 && !cancelled { condition.wait() }
            guard !cancelled, let (node, bucket) = queue.popLast() else {
                condition.broadcast()
                condition.unlock()
                return
            }
            busy += 1
            condition.unlock()

            let found = divide(read(node, bucket: bucket), parent: bucket)

            condition.lock()
            queue += found
            busy -= 1
            condition.broadcast()
            condition.unlock()
        }
    }

    /// node 直下だけを読み、node 自身の値と子の一覧を埋める。走査すべき子を返す
    @discardableResult
    public func read(_ node: DirNode, bucket: Int? = nil) -> [DirNode] {
        node.dirty = true
        node.ownSize = 0
        node.ownFiles = 0
        node.ownRecent = 0
        node.ownModified = 0
        node.bigFiles = []
        node.links = []
        node.inodes = []
        node.created = []
        node.children = []
        guard let entries = Listing.entries(at: node.path, device: device) else {
            // 別ボリュームは対象外。権限などで読めない場所だけを未計測にする
            var st = stat()
            node.unreadable = !(lstat(node.path, &st) == 0 && st.st_dev != device)
            return []
        }
        node.unreadable = false

        var descend: [DirNode] = []
        var linkedSize: Int64 = 0
        var created: [Int: Int64] = [:]
        for entry in entries {
            if entry.isDirectory {
                // 未ダウンロードのフォルダには入らない(取得が走るため)
                if entry.isDataless { continue }
                let child = DirNode(name: entry.name, parent: node)
                node.children.append(child)
                descend.append(child)
                continue
            }
            let size = entry.allocatedSize
            node.ownFiles += 1
            node.ownModified = max(node.ownModified, entry.modified)
            let recent = now - entry.created < options.recentWindow
            if entry.linkCount > 1 {
                node.links.append(LinkedFile(name: entry.name, inode: entry.inode, size: size,
                                             modified: entry.modified, recent: recent))
                // 途中経過の合計も、同じ実体は1回だけ数える
                lock.lock()
                if links.insert(entry.inode).inserted { linkedSize += size }
                lock.unlock()
                continue
            }
            node.inodes.append(entry.inode)
            node.ownSize += size
            if recent { node.ownRecent += size }
            if size > 0, now - entry.created < UsageDay.estimateWindow {
                created[days.index(Date(timeIntervalSince1970: TimeInterval(entry.created))), default: 0] += size
            }
            if size >= options.bigFileThreshold {
                node.bigFiles.append(BigFile(name: entry.name, size: size, modified: entry.modified))
            }
        }

        node.created = created.map { CreatedBytes(day: $0.key, bytes: $0.value) }

        lock.lock()
        reading = node
        totalFiles += node.ownFiles
        totalSize += node.ownSize + linkedSize
        if let bucket { buckets[bucket].size += node.ownSize + linkedSize }
        lock.unlock()
        return descend
    }
}
