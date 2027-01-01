import Foundation

public struct RefreshResult: Sendable {
    public enum Mode: Sendable, Equatable {
        case full
        case incremental(changed: Int)
    }
    public var tree: DirNode
    public var mode: Mode
    public var duration: TimeInterval
}

/// 前回の結果の読み込みと、差分または全体の走査
public struct Engine: Sendable {
    public let store: Store
    /// これより古い全体走査は、ずれの補正のためにやり直す
    public var fullScanInterval: TimeInterval = 30 * 86_400

    public init(store: Store) {
        self.store = store
        Listing.disableMaterialization()
    }

    /// 前回の結果。その後にこのアプリで消した項目は除く
    public func previous(root: String) -> DirNode? {
        guard let tree = try? store.loadTree(root: root) else { return nil }
        guard let last = try? store.snapshots(root: root).last,
              let removed = try? store.removals(since: last.time)
        else { return tree }
        let gone = removed.filter { item in
            var st = stat()
            return lstat(item.path, &st) != 0
        }
        return gone.isEmpty ? tree : tree.pruned(gone)
    }

    /// 最後に走査した時刻
    public func lastScan(root: String) -> Date? { (try? store.snapshots(root: root))?.last?.time }

    /// 呼び出したスレッドで走査する。取り消された場合は nil
    public func refresh(root: String, previous: DirNode?, forceFull: Bool = false,
                        onScanner: (DiskScanner) -> Void = { _ in }) throws -> RefreshResult? {
        let start = Date()
        guard let volume = VolumeInfo(path: root), let scanner = DiskScanner(root: root) else {
            throw StoreError(description: "対象を開けません: \(root)")
        }
        onScanner(scanner)
        // 走査中の変更を次回に拾えるように、開始前の ID を保存する
        let eventID = Changes.currentEventID()
        let uuid = Changes.volumeUUID(device: volume.device) ?? ""
        let last = try store.snapshots(root: root).last

        var tree: DirNode?
        var mode = RefreshResult.Mode.full
        var fullScanTime = start
        if !forceFull, let previous, let last, !uuid.isEmpty, last.uuid == uuid,
           start.timeIntervalSince(last.fullScanTime) < fullScanInterval,
           let changes = Changes.since(last.eventID, root: root) {
            let copy = previous.copy()
            mode = .incremental(changed: apply(changes, to: copy, scanner: scanner))
            tree = copy
            fullScanTime = last.fullScanTime
        }
        if tree == nil {
            let node = DirNode(name: root)
            scanner.scan(node)
            tree = node
        }
        guard let tree, !scanner.isCancelled else { return nil }

        try store.save(tree, snapshot: Snapshot(
            root: root, time: start, uuid: uuid, eventID: eventID,
            used: VolumeInfo(path: root)?.used ?? volume.used, fullScanTime: fullScanTime),
            incremental: mode != .full)
        try store.thin(root: root)
        return RefreshResult(tree: tree, mode: mode, duration: Date().timeIntervalSince(start))
    }

    /// 変化したフォルダだけを読み直す。読み直した数を返す
    func apply(_ changes: [Changes.Change], to tree: DirNode, scanner: DiskScanner) -> Int {
        var targets: [String: Bool] = [:]
        for change in changes {
            targets[change.path] = (targets[change.path] ?? false) || change.recursive
        }
        var count = 0
        var touched: [DirNode] = []
        var done = Set<ObjectIdentifier>()
        // 浅い順に処理し、親の読み直しで現れた子を後から扱えるようにする
        for (path, recursive) in targets.sorted(by: { $0.key.count < $1.key.count }) {
            if scanner.isCancelled { break }
            var current = path
            var node = tree.node(at: current)
            // 木にないフォルダは、存在する一番近い親を読み直す
            while node == nil, current.count > tree.path.count {
                current = (current as NSString).deletingLastPathComponent
                node = tree.node(at: current)
            }
            guard let node, done.insert(ObjectIdentifier(node)).inserted || recursive else { continue }
            count += 1
            if recursive {
                scanner.scan(node)
                touched.append(node)
                continue
            }
            reread(node, scanner: scanner)
            touched.append(node)
        }

        // 読み直した場所のハードリンクが、読み直していないフォルダではまだ普通のファイルのままのことがある
        var linked = Set<UInt64>()
        for node in touched {
            node.walk { linked.formUnion($0.links.map(\.inode)); return true }
        }
        if !linked.isEmpty {
            var stale: [DirNode] = []
            tree.walk { node in
                if node.inodes.contains(where: linked.contains) { stale.append(node) }
                return true
            }
            for node in stale where !scanner.isCancelled {
                reread(node, scanner: scanner)
                count += 1
            }
        }
        tree.aggregate()
        return count
    }

    /// フォルダ直下を読み直す。知っている子はそのまま使い、新しい子だけ走査する
    private func reread(_ node: DirNode, scanner: DiskScanner) {
        let known = Dictionary(node.children.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        node.children = scanner.read(node).map { child in
            if let old = known[child.name] { return old }
            scanner.scan(child)
            return child
        }
    }
}
