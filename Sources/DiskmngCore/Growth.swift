import Foundation

public struct Anomaly: Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case surge = "急増"
        case runaway = "暴走の疑い"
        case hoarding = "溜め込み"
        case orphan = "持ち主不明"
        case exhaustion = "枯渇予測"
    }
    public var kind: Kind
    public var path: String
    public var evidence: String
    public var id: String { kind.rawValue + path }
}

public struct GrowthItem: Sendable, Identifiable {
    public var path: String
    public var delta: Int64
    public var perDay: Double
    public var id: String { path }
}

public struct GrowthReport: Sendable {
    /// 比較した期間。記録がなければ nil
    public var interval: TimeInterval?
    /// フォルダごとの増減(このアプリで削除した分は除いて評価する)
    public var deltas: [String: Int64] = [:]
    public var items: [GrowthItem] = []
    public var anomalies: [Anomaly] = []

    public init() {}

    public func perDay(_ path: String) -> Double? {
        // 短い間の増減を1日分に引き伸ばすと、実際よりずっと大きく見える
        guard let interval, interval >= Growth.day, let delta = deltas[path] else { return nil }
        return Double(delta) / (interval / 86_400)
    }
}

public enum Growth {
    /// 速度の計算に使う最短の間隔
    public static let minimumInterval: TimeInterval = 3600
    static let day: TimeInterval = 86_400
    static let reportThreshold: Int64 = 100_000_000
    static let surgeThreshold: Int64 = 1_000_000_000

    /// window を指定すると、その期間の最初の記録と比べる。指定しなければ、1日以上前の一番新しい記録
    /// (なければ一番古い記録)と比べる
    public static func report(tree: DirNode, store: Store, rules: SafetyRules, window: TimeInterval? = nil,
                              trash: TrashBin = TrashBin(),
                              isOrphan: (String) -> Bool = { _ in false }) throws -> GrowthReport {
        let root = tree.path
        var report = GrowthReport()
        let snapshots = try store.snapshots(root: root)
        guard let current = snapshots.last else { return report }
        func age(_ snapshot: Snapshot) -> TimeInterval { current.time.timeIntervalSince(snapshot.time) }
        let found = window.map { window in snapshots.firstIndex { age($0) <= window } }
            ?? (snapshots.lastIndex { age($0) >= day } ?? snapshots.indices.first)
        guard let baselineIndex = found, age(snapshots[baselineIndex]) >= minimumInterval else { return report }
        let baseline = snapshots[baselineIndex]
        let interval = current.time.timeIntervalSince(baseline.time)
        let days = interval / 86_400
        report.interval = interval

        let base = try store.sizes(root: root, at: baseline.id)
        var removed: [String: Int64] = [:]
        for removal in try store.removals(since: baseline.time) {
            // アプリの画面から消したものには、データボリュームの接頭辞がない
            var path = root == Paths.dataVolume && !removal.path.hasPrefix(root) ? root + removal.path : removal.path
            while path.count >= root.count, path != "/" {
                removed[path, default: 0] += removal.size
                path = (path as NSString).deletingLastPathComponent
            }
        }

        // ゴミ箱へ移した分は、元の場所から減ってゴミ箱で増える。両方を含む親では打ち消し合うので、足し戻さない
        let bin = tree.node(at: trash.path) ?? tree.node(at: Paths.dataVolume + trash.path)
        let binPath = bin?.path ?? ""
        let binGrowth = max(0, (bin?.size ?? 0) - (base[binPath] ?? 0))

        tree.walkPaths { node, path in
            var back = removed[path] ?? 0
            if !binPath.isEmpty, binPath.hasPrefix(path.hasSuffix("/") ? path : path + "/") {
                back = max(0, back - binGrowth)
            }
            let delta = node.size - (base[path] ?? 0) + back
            // 履歴に残さない小さなフォルダは比較しない
            // 親は子より小さくならないので、親が比較の対象外なら中も対象外
            guard base[path] != nil || delta >= reportThreshold else { return false }
            report.deltas[path] = delta
            return true
        }

        // ゴミ箱が増えるのは利用者が捨てたからなので、気になる増え方には挙げない
        report.items = culprits(tree, deltas: report.deltas).filter { !trash.contains($0.path) }.map {
            GrowthItem(path: $0.path, delta: $0.delta, perDay: Double($0.delta) / max(1, days))
        }.sorted { $0.delta > $1.delta }

        report.anomalies = try anomalies(
            report: report, snapshots: snapshots, baselineIndex: baselineIndex, store: store,
            rules: rules, isOrphan: isOrphan)
        if let exhaustion = exhaustion(snapshots: snapshots, baseline: baseline, root: root) {
            report.anomalies.insert(exhaustion, at: 0)
        }
        return report
    }

    /// 増加が集中しているところまで降りて、原因のフォルダを返す
    static func culprits(_ node: DirNode, deltas: [String: Int64]) -> [(path: String, delta: Int64)] {
        let path = node.path
        guard let delta = deltas[path], delta >= reportThreshold else { return [] }
        let grown = node.children.filter { (deltas[$0.path] ?? 0) >= reportThreshold }
        let explained = grown.reduce(Int64(0)) { $0 + (deltas[$1.path] ?? 0) }
        if Double(explained) >= Double(delta) * 0.8 {
            return grown.flatMap { culprits($0, deltas: deltas) }
        }
        return [(path, delta)]
    }

    private static func anomalies(
        report: GrowthReport, snapshots: [Snapshot], baselineIndex: Int, store: Store,
        rules: SafetyRules, isOrphan: (String) -> Bool
    ) throws -> [Anomaly] {
        guard let interval = report.interval else { return [] }
        let root = snapshots[0].root
        let days = interval / 86_400
        let baseline = snapshots[baselineIndex]
        let oldest = baselineIndex > 0 ? try store.sizes(root: root, at: snapshots[0].id) : [:]
        let pastDays = baseline.time.timeIntervalSince(snapshots[0].time) / 86_400
        let recent = try snapshots.suffix(4).map { try store.sizes(root: root, at: $0.id) }
        let base = try store.sizes(root: root, at: baseline.id)

        var result: [Anomaly] = []
        for item in report.items {
            let amount = ByteFormat.string(item.delta)
            let span = String(format: "%.1f日間で +%@", days, amount)
            let path = Paths.display(item.path)

            if item.delta >= surgeThreshold, pastDays >= 1, let start = oldest[item.path],
               let end = base[item.path] {
                let past = max(0, Double(end - start) / pastDays)
                if item.perDay > past * 3 {
                    result.append(Anomaly(kind: .surge, path: item.path,
                        evidence: "\(span)。過去の平均は \(ByteFormat.string(Int64(past)))/日"))
                }
            }
            if rules.isLogOrTemporary(path), item.perDay > 1e9 {
                result.append(Anomaly(kind: .runaway, path: item.path,
                    evidence: "\(span)。ログや一時ファイルが急に増えています"))
            }
            if rules.isCache(path), recent.count >= 4 {
                let values = recent.map { $0[item.path] ?? 0 }
                if zip(values, values.dropFirst()).allSatisfy({ $0 < $1 }) {
                    result.append(Anomaly(kind: .hoarding, path: item.path,
                        evidence: "\(span)。直近の記録で増え続けています"))
                }
            }
            if isOrphan(path) {
                result.append(Anomaly(kind: .orphan, path: item.path,
                    evidence: "\(span)。対応するアプリが見つかりません"))
            }
        }
        return result
    }

    static func exhaustion(snapshots: [Snapshot], baseline: Snapshot, root: String) -> Anomaly? {
        guard let current = snapshots.last, let volume = VolumeInfo(path: root) else { return nil }
        let days = current.time.timeIntervalSince(baseline.time) / 86_400
        // 短い間隔の増減から先を予測しない
        guard days >= 1 else { return nil }
        let perDay = Double(current.used - baseline.used) / days
        guard perDay > 0 else { return nil }
        let remaining = Double(volume.free) / perDay
        guard remaining <= 30 else { return nil }
        return Anomaly(kind: .exhaustion, path: root, evidence: String(
            format: "このペース(%@/日)だと約%.0f日で空きがなくなります",
            ByteFormat.string(Int64(perDay)), remaining))
    }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
