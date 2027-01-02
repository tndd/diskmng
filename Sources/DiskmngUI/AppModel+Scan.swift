import AppKit
import DiskmngCore
import SwiftUI

/// 走査中のスキャナを別スレッドから受け取る入れ物
final class ScannerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var scanner: DiskScanner?
    private var cancelled = false

    func set(_ value: DiskScanner) {
        lock.lock(); defer { lock.unlock() }
        scanner = value
        if cancelled { value.cancel() }
    }
    var progress: ScanProgress? {
        lock.lock(); defer { lock.unlock() }
        return scanner?.progress
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        scanner?.cancel()
    }
}

/// 走査と、その結果から画面に出すものを集める処理
extension AppModel {
    /// 前回の結果を出した後に、走査するかどうか
    enum ScanPolicy { case never, ifNeeded, always }

    /// 走査が終わった時におよそどれくらいになるか。進み具合の目安に使う
    var expectedSize: Int64? {
        if let tree { return tree.size }
        return root == Paths.dataVolume ? VolumeInfo(path: Paths.dataVolume)?.used : nil
    }

    /// 全体を走査している間は、概要の代わりに組み上がる図を見せる。他の画面は前回の結果のまま使える
    var isBuilding: Bool {
        isScanning && section != .apps && (tree == nil || section == .overview && progress?.isWhole == true)
    }

    /// 起動した時は前回の結果を出すだけにして、走査は利用者が始める
    func start() async {
        appearance.apply()
        section = initialSection()
        defer { hasStarted = true }
        guard root == nil, let target = initialRoot(),
              FileManager.default.fileExists(atPath: target) else { return }
        select(root: target, scan: scanOnLaunch ? .always : .never)
    }

    private func initialSection() -> Section {
        switch startSection {
        case .overview: .overview
        case .disk: .disk
        case .files: .files
        case .apps: .apps
        case .growth: .growth
        case .last:
            defaults.string(forKey: "lastSection")
                .flatMap(Section.init(rawValue:))
                .flatMap { $0 == .settings ? nil : $0 } ?? .overview
        }
    }

    private func initialRoot() -> String? {
        switch defaultScanTarget {
        case .last: defaults.string(forKey: "root")
        case .dataVolume: Paths.dataVolume
        case .home: NSHomeDirectory()
        case .custom: customScanRoot ?? defaults.string(forKey: "root")
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "スキャン"
        if panel.runModal() == .OK, let url = panel.url { select(root: url.path) }
    }

    func select(root path: String, scan: ScanPolicy = .ifNeeded) {
        guard !isBusy, let engine else {
            if engine == nil { message = "記録の保存先を開けません" }
            return
        }
        root = path
        defaults.set(path, forKey: "root")
        colors.prepare(root: path)
        discard(tree)
        discard(lastRemoval?.before)
        tree = nil
        clearScreen()
        report = GrowthReport()
        changeNote = defaults.data(forKey: changeKey).flatMap { try? JSONDecoder().decode(ChangeNote.self, from: $0) }
        // 前回の候補をすぐに見せる。読み込みが終わったら、今のものに替える
        candidates = savedCandidates
        picked = Set((candidates ?? []).filter { $0.group == .easy }.flatMap(\.paths))
        largeFiles = nil
        fileSelection = []
        lastRemoval = nil
        lastScan = nil
        isLoading = true
        status = ""
        // 記録を読むのとは関係なく測れるので、待たずに始める
        Task { await measureTrash() }
        Task {
            let (previous, time) = await Task.detached {
                (engine.previous(root: path), engine.lastScan(root: path))
            }.value
            if let previous {
                lastScan = time
                show(previous)
            } else {
                candidates = nil
                picked = []
                changeNote = nil
            }
            isLoading = false
            if scan == .always || scan == .ifNeeded && previous == nil {
                refresh()
                if previous != nil { await prepareScreens() }
            } else {
                await collect()
            }
        }
    }

    func refresh(forceFull: Bool = false) {
        guard let root, let engine, !isBusy else { return }
        isScanning = true
        progress = nil
        status = tree == nil ? "スキャンしています" : "変化を調べています"
        box = ScannerBox()
        let box = box
        let previous = tree
        let poll = Task {
            while !Task.isCancelled {
                progress = box.progress
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        Task {
            defer {
                poll.cancel()
                isScanning = false
                progress = nil
            }
            do {
                let result = try await Task.detached {
                    try engine.refresh(root: root, previous: previous, forceFull: forceFull,
                                       onScanner: { box.set($0) })
                }.value
                guard let result else {
                    status = "スキャンを中止しました"
                    return
                }
                discard(lastRemoval?.before)
                lastRemoval = nil
                lastScan = engine.lastScan(root: root)
                show(result.tree)
                let seconds = String(format: "%.1f秒", result.duration)
                switch result.mode {
                case .full: status = "全体をスキャンしました(\(seconds))"
                case .incremental(let count): status = "\(count)か所の変化を反映しました(\(seconds))"
                }
                async let trash: Void = measureTrash()
                await collect()
                await trash
            } catch {
                message = "スキャンできませんでした: \(error)"
                status = ""
            }
        }
    }

    func cancelScan() { box.cancel() }

    // MARK: - 画面に出すものを集める

    private var candidatesKey: String { "candidates." + (root ?? "") }
    private var changeKey: String { "change." + (root ?? "") }

    private var savedCandidates: [Candidate]? {
        defaults.data(forKey: candidatesKey).flatMap { try? JSONDecoder().decode([Candidate].self, from: $0) }
    }

    /// 候補、大きなファイル、増減は互いに関係がないので、同時に調べる
    private func collect() async {
        async let screens: Void = prepareScreens()
        async let changes: Void = updateReport()
        _ = await (screens, changes)
    }

    /// 全フォルダを調べるので、裏で先に済ませておく。画面を開いた時に待たせない
    func prepareScreens() async {
        guard let tree else { return }
        async let candidates: Void = prepareCandidates(tree)
        async let files: Void = prepareLargeFiles(tree)
        _ = await (candidates, files)
    }

    private func prepareCandidates(_ tree: DirNode) async {
        let rules = rules
        let found = await Task.detached {
            Cleanup.candidates(tree, rules: rules) { FileManager.default.fileExists(atPath: $0) }
        }.value
        guard self.tree === tree else { return }
        // 選び直した内容は保つ。初めて見つかったものだけ初期値にする
        let known = Set((candidates ?? []).flatMap(\.paths))
        withAnimation(soft()) {
            picked = Set(found.flatMap { candidate in
                candidate.paths.filter { known.contains($0) ? picked.contains($0) : candidate.group == .easy }
            })
            candidates = found
        }
        if let data = try? JSONEncoder().encode(found) { defaults.set(data, forKey: candidatesKey) }
    }

    private func prepareLargeFiles(_ tree: DirNode) async {
        let rules = rules
        let files = await Task.detached {
            LargeFile.group(Cleanup.largeFiles(tree, rules: rules) { FileManager.default.fileExists(atPath: $0) }) {
                var st = stat()
                return lstat($0, &st) == 0 ? Int64(st.st_blocks) * 512 : nil
            }
        }.value
        guard self.tree === tree else { return }
        withAnimation(soft()) { largeFiles = files }
        fileSelection.formIntersection(files.map(\.id))
    }

    private func updateReport() async {
        guard let tree, let store else { return }
        let rules = rules
        let found = await Task.detached {
            let catalog = AppCatalog()
            let installed = catalog.installedIDs()
            return (try? Growth.report(tree: tree, store: store, rules: rules, isOrphan: { path in
                guard let id = AppCatalog.ownerID(of: path), !id.hasPrefix("com.apple.") else { return false }
                return !installed.contains(id)
                    && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil
            })) ?? GrowthReport()
        }.value
        // 調べている間に別の結果に替わっていたら捨てる
        guard self.tree === tree else { return }
        report = found
        changeNote = ChangeNote(found, root: tree.path, rules: rules)
        defaults.set(try? JSONEncoder().encode(changeNote), forKey: changeKey)
    }

    /// 「増加」の画面に出すもの。どれも同じ期間で比べる
    func growth(_ span: GrowthSpan) async -> GrowthData {
        guard let root, let store, let tree else { return GrowthData() }
        let rules = rules
        return await Task.detached {
            var data = GrowthData()
            var samples = ((try? store.snapshots(root: root)) ?? []).map { (time: $0.time, used: $0.used) }
            // 別のボリュームを見ている時は、起動ディスクの記録を混ぜない
            if VolumeInfo(path: root)?.device == VolumeInfo(path: Paths.dataVolume)?.device {
                samples += (try? store.usage()) ?? []
            }
            // 一部のフォルダだけでは、ディスク全体の過去は推定できない
            let whole = root == Paths.dataVolume
            let days = UsageDay.series(samples: samples, created: whole ? tree.createdByDay() : [:])
            data.days = days.filter { day in span.days.map { days.last!.id - day.id <= $0 } ?? true }

            let window = span.days.map { Double($0) * 86_400 } ?? .greatestFiniteMagnitude
            let holdings = Holding.pick(tree, rules: rules)
            let compared = (try? Holding.compare(holdings, store: store, root: root, window: window)) ?? (holdings: holdings, since: nil)
            data.holdings = compared.holdings
            data.since = compared.since
            let report = (try? Growth.report(tree: tree, store: store, rules: rules, window: window)) ?? GrowthReport()
            data.interval = report.interval
            data.places = GrowthPlace.group(report.interval == nil ? Self.estimates(tree)
                                            : report.items.map { ($0.path, $0.delta) }, rules: rules)
            return data
        }.value
    }

    /// 記録がない間の推定。直近7日に作られたファイルが集まる場所
    nonisolated private static func estimates(_ tree: DirNode) -> [(path: String, amount: Int64)] {
        var result: [DirNode] = []
        func visit(_ node: DirNode) {
            guard node.recent >= 100_000_000 else { return }
            let heavy = node.children.filter { $0.recent >= 100_000_000 }
            if Double(heavy.reduce(0) { $0 + $1.recent }) >= Double(node.recent) * 0.8 {
                heavy.forEach(visit)
            } else {
                result.append(node)
            }
        }
        visit(tree)
        return result.sorted { $0.recent > $1.recent }.prefix(20).map { ($0.path, $0.recent) }
    }
}
