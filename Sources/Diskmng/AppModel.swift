import AppKit
import DiskmngCore
import Observation
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "概要", disk = "ディスク", files = "大きなファイル", apps = "アプリ", growth = "増加", developer = "開発者向け"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .disk: "internaldrive"
        case .files: "doc.fill"
        case .growth: "chart.line.uptrend.xyaxis"
        case .developer: "hammer"
        case .apps: "square.grid.2x2"
        }
    }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case treemap, sunburst, list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .treemap: "ツリーマップ"
        case .sunburst: "サンバースト"
        case .list: "リスト"
        }
    }
    var symbol: String {
        switch self {
        case .treemap: "rectangle.3.group"
        case .sunburst: "chart.pie"
        case .list: "list.bullet.indent"
        }
    }
}

enum ColorMode: String, CaseIterable, Identifiable {
    case branch = "場所", safety = "安全度", growth = "増加"
    var id: String { rawValue }
}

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

/// 直前の削除。画面下に結果を出し、ゴミ箱に入れた場合は取り消せるようにする
struct Removal {
    var count: Int
    var size: Int64
    /// 完全に削除した時に、実際に増えた空き容量
    var freed: Int64?
    var trashed: [TrashedItem]
    /// 削除の前後の木。取り消した時に走査せずに戻す
    var before: DirNode?
    var after: DirNode?
}

@MainActor @Observable
final class AppModel {
    /// 前回の結果を出した後に、走査するかどうか
    enum ScanPolicy { case never, ifNeeded, always }

    var theme = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .standard {
        didSet { defaults.set(theme.rawValue, forKey: "theme") }
    }
    var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            appearance.apply()
        }
    }
    var scanOnLaunch = UserDefaults.standard.bool(forKey: "scanOnLaunch") {
        didSet { defaults.set(scanOnLaunch, forKey: "scanOnLaunch") }
    }

    var section: Section = .overview
    var mode: ViewMode = .treemap
    var colorMode: ColorMode = .branch

    private(set) var root: String?
    private(set) var tree: DirNode?
    private(set) var current: DirNode?
    /// 表示中のフォルダ直下(ファイルも含む)
    private(set) var items: [Item] = []
    var selection = Set<String>()
    var expanded = Set<String>()
    /// ツリーマップの図で、クリックして中身を展開したフォルダ
    var unfolded = Set<String>()
    /// 図で読んだフォルダの中身。マウスを動かすたびに読み直さないようにする
    @ObservationIgnored private var listed: [String: [Item]] = [:]

    @ObservationIgnored private var outlined: [ObjectIdentifier: [Item]] = [:]

    private(set) var isScanning = false
    /// 前回の結果を読み込んでいる間
    private(set) var isLoading = false
    private(set) var lastScan: Date?
    /// ゴミ箱の中身の大きさ。読めない場合は nil
    private(set) var trashSize: Int64?
    private(set) var isEmptyingTrash = false
    /// ゴミ箱を空にして増えた空き容量。お知らせを閉じるまで残す
    private(set) var emptied: Int64?
    private(set) var lastRemoval: Removal?
    private(set) var progress: ScanProgress?
    private(set) var status = ""
    private(set) var report = GrowthReport()
    private(set) var volume: VolumeInfo?

    /// 概要に出す候補と、選んでいるもの。画面を移っても集め直さず、選択も保つ
    private(set) var candidates: [Candidate]?
    var picked = Set<String>()
    @ObservationIgnored private var candidatesTree: DirNode?

    private(set) var cart: [CartItem] = []
    private(set) var reclaimable: Int64?
    var message: String?
    /// 中身が変わっていたので止めた項目。確認が取れたら削除する
    var changed: (items: [CartItem], permanently: Bool)?
    @ObservationIgnored private var verdicts: [String: Verdict] = [:]
    /// フォルダごとに固定した色の番号。次に起動しても変えない
    @ObservationIgnored private var folderColors =
        UserDefaults.standard.dictionary(forKey: AppModel.colorsKey) as? [String: Int] ?? [:]

    let rules = SafetyRules()
    let store: Store?
    private let engine: Engine?
    private var box = ScannerBox()
    private let defaults = UserDefaults.standard

    init() {
        store = try? Store()
        engine = store.map { Engine(store: $0) }
        Listing.disableMaterialization()
    }

    var trash: Trash { Trash(rules: rules, store: store) }
    var cartSize: Int64 { cart.reduce(0) { $0 + $1.size } }

    var hasFullDiskAccess: Bool {
        // このファイルはフルディスクアクセスがないと開けない
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = Darwin.open(path, O_RDONLY)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    // MARK: - 走査

    /// 走査が終わった時におよそどれくらいになるか。進み具合の目安に使う
    var expectedSize: Int64? {
        if let tree { return tree.size }
        return root == Paths.dataVolume ? VolumeInfo(path: Paths.dataVolume)?.used : nil
    }

    var isBusy: Bool { isScanning || isLoading }

    /// 起動した時は前回の結果を出すだけにして、走査は利用者が始める
    func start() async {
        appearance.apply()
        guard root == nil, let saved = defaults.string(forKey: "root"),
              FileManager.default.fileExists(atPath: saved) else { return }
        select(root: saved, scan: scanOnLaunch ? .always : .never)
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
        tree = nil
        current = nil
        items = []
        selection = []
        expanded = []
        unfolded = []
        listed = [:]
        outlined = [:]
        verdicts = [:]
        cart = []
        report = GrowthReport()
        candidates = nil
        candidatesTree = nil
        picked = []
        lastRemoval = nil
        lastScan = nil
        isLoading = true
        status = ""
        Task {
            let (previous, time) = await Task.detached {
                (engine.previous(root: path), engine.lastScan(root: path))
            }.value
            if let previous {
                lastScan = time
                show(previous)
            }
            isLoading = false
            if scan == .always || scan == .ifNeeded && previous == nil {
                refresh()
            } else {
                await measureTrash()
                await updateReport()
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
                lastRemoval = nil
                lastScan = engine.lastScan(root: root)
                show(result.tree)
                let seconds = String(format: "%.1f秒", result.duration)
                switch result.mode {
                case .full: status = "全体をスキャンしました(\(seconds))"
                case .incremental(let count): status = "\(count)か所の変化を反映しました(\(seconds))"
                }
                await measureTrash()
                await updateReport()
            } catch {
                message = "スキャンできませんでした: \(error)"
                status = ""
            }
        }
    }

    func cancelScan() { box.cancel() }

    /// 消せる候補を集める。全フォルダを調べるので、画面とは別のスレッドで行う
    func collectCandidates() async {
        guard let tree, candidatesTree !== tree else { return }
        let rules = rules
        let found = await Task.detached {
            Cleanup.candidates(tree, rules: rules) { FileManager.default.fileExists(atPath: $0) }
        }.value
        guard self.tree === tree else { return }
        // 選び直した内容は、削除や再スキャンの後も保つ。初めて見つかったものだけ初期値にする
        let known = Set((candidates ?? []).map(\.id))
        picked = Set(found.filter {
            known.contains($0.id) ? picked.contains($0.id) : $0.level == .regenerable
        }.map(\.id))
        candidates = found
        candidatesTree = tree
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
        if self.tree === tree { report = found }
    }

    /// 新しい木に差し替える。表示中の場所は保つ
    private func show(_ newTree: DirNode) {
        var path = current?.path
        tree = newTree
        listed = [:]
        outlined = [:]
        verdicts = [:]
        volume = VolumeInfo(path: newTree.path)
        assignColors(newTree)
        var node: DirNode?
        while node == nil, let candidate = path, candidate.count > newTree.path.count {
            node = newTree.node(at: candidate)
            path = (candidate as NSString).deletingLastPathComponent
        }
        open(node ?? newTree, keepSelection: true)
    }

    // MARK: - 前回見せた図

    /// 概要で最後に見せた内訳。次に起動した時はここから始め、変わった分だけ動かす
    var lastCapacity: CapacityLook? {
        get {
            root.flatMap { defaults.data(forKey: "capacity." + $0) }
                .flatMap { try? JSONDecoder().decode(CapacityLook.self, from: $0) }
        }
        set {
            guard let root, let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: "capacity." + root)
        }
    }

    /// 増加の帯が前に見せた時から変わっていれば true。今の値は次の比較のために残す
    func growthMoved(_ amounts: [Int64]) -> Bool {
        guard let root else { return true }
        let key = "growthBars." + root
        let old = (defaults.array(forKey: key) as? [Int])?.map(Int64.init)
        defaults.set(amounts.map(Int.init), forKey: key)
        guard let old else { return true }
        return Motion.moved(old, amounts, whole: amounts.reduce(0, +), share: 0.02)
    }

    // MARK: - 色

    /// 色の並びを変えた場合は名前も変えて、割り当て直す
    private static let colorsKey = "folderColors.2"

    private func anchor(_ path: String) -> String {
        FolderColors.anchor(of: Paths.display(path), root: Paths.display(tree?.path ?? root ?? "/"),
                            home: rules.home)
    }

    private func assign(_ anchors: [String]) {
        let before = folderColors.count
        FolderColors.assign(anchors, to: &folderColors, count: Palette.branchCount)
        if folderColors.count != before { defaults.set(folderColors, forKey: Self.colorsKey) }
    }

    /// 大きい順に色を決めておく。どちらの図を先に開いても同じ色になる
    private func assignColors(_ tree: DirNode) {
        var folders = [tree]
        if let home = tree.node(at: tree.path == Paths.dataVolume ? Paths.dataVolume + rules.home : rules.home),
           home !== tree {
            folders.append(home)
        }
        for folder in folders {
            var seen = Set<String>()
            assign(folder.children.sorted { $0.size > $1.size }.map { anchor($0.path) }
                .filter { seen.insert($0).inserted })
        }
    }

    /// 走査中の図で使う色の番号。結果の図と同じ色にし、まだ決まっていないフォルダには仮の色を使う。
    /// ここでは割り当てない(大きさの順が分かってから決めるため)
    func provisionalColor(_ path: String) -> Int {
        let key = anchor(path)
        return folderColors[key] ?? key.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
    }

    /// 1日ごとの使用量。記録がない日は、ファイルの作成日から推定する
    func usageDays() async -> [UsageDay] {
        guard let root, let store, let tree else { return [] }
        return await Task.detached {
            var samples = ((try? store.snapshots(root: root)) ?? []).map { (time: $0.time, used: $0.used) }
            // 別のボリュームを見ている時は、起動ディスクの記録を混ぜない
            if VolumeInfo(path: root)?.device == VolumeInfo(path: Paths.dataVolume)?.device {
                samples += (try? store.usage()) ?? []
            }
            // 一部のフォルダだけでは、ディスク全体の過去は推定できない
            let whole = root == Paths.dataVolume
            return UsageDay.series(samples: samples, created: whole ? tree.createdByDay() : [:])
        }.value
    }

    /// 大きさと増減を並べる銘柄と、比べた時点
    func holdings() async -> (holdings: [Holding], since: Date?) {
        guard let root, let store, let tree else { return ([], nil) }
        let rules = rules
        return await Task.detached {
            let picked = Holding.pick(tree, rules: rules)
            return (try? Holding.compare(picked, store: store, root: root)) ?? (picked, nil)
        }.value
    }

    // MARK: - アプリ

    /// アプリと、関連するデータの大きさ。測るのに時間がかかるので記録し、次に起動した時はその値から出す
    private(set) var apps: [AppInfo] = []
    private(set) var appData: [String: Int64] = [:]
    private(set) var isLoadingApps = false
    /// 起動してから一覧を作り直したか、と大きさを測り直したアプリ
    @ObservationIgnored private var appsListed = false
    @ObservationIgnored private var measuredApps = Set<String>()

    private struct AppsRecord: Codable {
        var apps: [AppInfo]
        var data: [String: Int64]
    }

    func loadApps() async {
        guard !isLoadingApps, !appsListed || measuredApps.count < apps.count else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        if !appsListed {
            if apps.isEmpty, let data = defaults.data(forKey: "apps"),
               let record = try? JSONDecoder().decode(AppsRecord.self, from: data) {
                apps = record.apps.filter { FileManager.default.fileExists(atPath: $0.path) }
                appData = record.data
            }
            let found = await Task.detached { AppCatalog().apps() }.value
            let known = Dictionary(apps.map { ($0.id, $0.size) }, uniquingKeysWith: { a, _ in a })
            // 見て分かるほど変わっていなければ、前の値のままにして並びを動かさない
            apps = found.map { app in
                var app = app
                if let old = known[app.id], !Motion.sizeMoved(old, app.size) { app.size = old }
                return app
            }
            appsListed = true
        }
        for app in apps where !measuredApps.contains(app.id) {
            if Task.isCancelled { break }
            let size = await Task.detached {
                AppCatalog().relatedFiles(for: app).filter(\.preselected).reduce(Int64(0)) { $0 + $1.size }
            }.value
            if appData[app.id].map({ Motion.sizeMoved($0, size) }) ?? true { appData[app.id] = size }
            measuredApps.insert(app.id)
        }
        // 途中で画面を離れた時も、測れた分は残す
        if let data = try? JSONEncoder().encode(AppsRecord(apps: apps, data: appData)) {
            defaults.set(data, forKey: "apps")
        }
    }

    /// 削除したアプリを一覧から外す。他のアプリは測り直さない
    func forgetMissingApps() {
        apps.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
    }

    /// フォルダの色の番号
    func colorIndex(_ path: String) -> Int {
        let key = anchor(path)
        if folderColors[key] == nil { assign([key]) }
        return folderColors[key] ?? 0
    }

    // MARK: - 移動と選択

    func open(_ node: DirNode, keepSelection: Bool = false) {
        current = node
        items = contents(of: node)
        if !keepSelection { selection = [] }
    }

    func contents(of node: DirNode) -> [Item] {
        let path = node.path
        if let cached = listed[path] { return cached }
        let found = Items.children(of: node, listFiles: true)
        listed[path] = found
        return found
    }

    /// フォルダと大きいファイルだけの中身。ディスクは読まない
    func outline(of node: DirNode) -> [Item] {
        let id = ObjectIdentifier(node)
        if let cached = outlined[id] { return cached }
        let found = Items.children(of: node, listFiles: false)
        outlined[id] = found
        return found
    }

    func goUp() {
        if let parent = current?.parent {
            let child = current?.path
            open(parent)
            if let child { selection = [child] }
        }
    }

    func reveal(path: String) {
        guard let tree else { return }
        var folder = path
        while folder.count > tree.path.count {
            folder = (folder as NSString).deletingLastPathComponent
            if let node = tree.node(at: folder) {
                open(node)
                selection = [path]
                section = .disk
                return
            }
        }
    }

    func item(at path: String) -> Item? {
        if let item = items.first(where: { $0.id == path }) { return item }
        if let node = tree?.node(at: path) {
            return Item(id: path, path: path, name: node.name, size: node.size, modified: node.modified,
                        kind: .folder, node: node)
        }
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Item(id: path, path: path, name: (path as NSString).lastPathComponent,
                    size: Int64(st.st_blocks) * 512, modified: Int64(st.st_mtimespec.tv_sec), kind: .file)
    }

    func verdict(_ path: String) -> Verdict {
        if let cached = verdicts[path] { return cached }
        let verdict = rules.verdict(for: Paths.display(path))
        verdicts[path] = verdict
        return verdict
    }

    // MARK: - 回収かごと削除

    func addSelectionToCart() { add(paths: selection.sorted()) }

    func add(paths: [String]) {
        for entry in cartItems(paths.filter { path in
            !cart.contains { path == $0.path || path.hasPrefix($0.path + "/") }
        }) {
            cart.removeAll { $0.path.hasPrefix(entry.path + "/") }
            cart.append(entry)
        }
        estimate()
    }

    /// 削除の対象にできるものだけを返し、できないものは理由を知らせる
    func cartItems(_ paths: [String]) -> [CartItem] {
        var result: [CartItem] = []
        var refused: [String] = []
        for path in paths {
            guard let item = item(at: path), item.kind != .rest else { continue }
            if let reason = trash.refusal(path) {
                refused.append("\(item.name): \(reason)")
                continue
            }
            // 作り直されるものは使うたびに中身が変わるので、変化を確かめない
            let expected = verdict(path).level == .regenerable ? nil : item.node.map(Contents.init)
            if let entry = CartItem(path: path, size: item.size, expected: expected) { result.append(entry) }
        }
        if !refused.isEmpty { message = "削除できません\n" + refused.prefix(5).joined(separator: "\n") }
        return result
    }

    func removeFromCart(_ path: String) {
        cart.removeAll { $0.path == path }
        estimate()
    }

    func emptyCart() {
        cart = []
        estimate()
    }

    private func estimate() {
        reclaimable = nil
        let paths = cart.map(\.path)
        guard !paths.isEmpty else { return }
        Task {
            let total = await Task.detached { paths.reduce(Int64(0)) { $0 + Trash.reclaimableSize($1) } }.value
            if paths == cart.map(\.path) { reclaimable = total }
        }
    }

    func remove(_ targets: [CartItem], permanently: Bool) async {
        let trash = trash, before = tree
        let (result, after) = await Task.detached {
            let result = trash.remove(targets, permanently: permanently)
            // 走査し直さずに、消した分だけを画面に反映する
            let after = result.removed.isEmpty ? nil : before?.pruned(result.removed.map { ($0.path, $0.size) })
            return (result, after)
        }.value
        let removed = Set(result.removed.map(\.path))
        cart.removeAll { removed.contains($0.path) }
        selection.subtract(removed)
        estimate()
        if !removed.isEmpty {
            if let after, tree === before { show(after) }
            emptied = nil
            lastRemoval = Removal(count: removed.count, size: result.removed.reduce(0) { $0 + $1.size },
                                  freed: permanently ? result.freed : nil, trashed: result.trashed,
                                  before: before, after: after)
        }

        var lines = result.failed.prefix(5).map { "\($0.item.path): \($0.reason)" }
        lines += result.runningAgents.map { "ジョブ \($0) は停止できませんでした" }
        if !lines.isEmpty { message = lines.joined(separator: "\n") }
        if !result.changed.isEmpty { changed = (result.changed, permanently) }
        await measureTrash()
    }

    /// 直前にゴミ箱へ入れたものを、元の場所に戻す
    func undoRemoval() async {
        guard let removal = lastRemoval, !removal.trashed.isEmpty, !isBusy else { return }
        lastRemoval = nil
        let trash = trash
        let (failed, restored) = await Task.detached {
            let failed = trash.restore(removal.trashed)
            let still = failed.map { (path: $0.item.item.path, size: $0.item.item.size) }
            return (failed, still.isEmpty ? removal.before : removal.before?.pruned(still))
        }.value
        if let restored, tree === removal.after { show(restored) }
        if !failed.isEmpty {
            message = "元に戻せなかった項目があります。ゴミ箱に残っています\n"
                + failed.prefix(5).map { "\($0.item.item.path): \($0.reason)" }.joined(separator: "\n")
        }
        await measureTrash()
    }

    func dismissRemoval() {
        lastRemoval = nil
        emptied = nil
    }

    // MARK: - ゴミ箱

    private func measureTrash() async {
        trashSize = await Task.detached { TrashBin().size() }.value
        volume = tree.flatMap { VolumeInfo(path: $0.path) }
    }

    func emptyTrash() async {
        guard !isBusy, !isEmptyingTrash else { return }
        isEmptyingTrash = true
        defer { isEmptyingTrash = false }
        // 中身がなくなると取り消せない
        lastRemoval = nil
        let before = tree, free = volume?.free ?? 0, bin = TrashBin()
        let (failed, after) = await Task.detached {
            let failed = bin.empty()
            let node = before?.node(at: bin.path) ?? before?.node(at: Paths.dataVolume + bin.path)
            guard let failed, let node else { return (failed, nil as DirNode?) }
            let gone = node.children.map { (name: $0.name, size: $0.size) }
                + node.bigFiles.map { (name: $0.name, size: $0.size) }
            let base = node.path + "/"
            return (failed, before?.pruned(gone.filter { !failed.contains($0.name) }.map { (base + $0.name, $0.size) }))
        }.value
        if let after, tree === before { show(after) }
        await measureTrash()
        if let failed {
            let freed = max(0, (volume?.free ?? 0) - free)
            emptied = freed
            if !failed.isEmpty {
                message = "\(failed.count)項目を消せませんでした: " + failed.prefix(5).joined(separator: "、")
            }
        } else {
            message = "ゴミ箱の中を読めません。Finder で空にしてください"
        }
    }

    func removeChanged() async {
        guard let changed else { return }
        self.changed = nil
        let items = changed.items.map { item in
            var item = item
            item.expected = nil
            return item
        }
        await remove(items, permanently: changed.permanently)
    }

    func showInFinder(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }
}
