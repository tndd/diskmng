import AppKit
import DiskmngCore
import Observation
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "概要", disk = "ディスク", growth = "増加", apps = "アプリ", developer = "開発者向け"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .disk: "internaldrive"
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

@MainActor @Observable
final class AppModel {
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

    private(set) var isScanning = false
    private(set) var progress: ScanProgress?
    private(set) var status = ""
    private(set) var report = GrowthReport()
    private(set) var volume: VolumeInfo?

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

    func start() async {
        guard root == nil, let saved = defaults.string(forKey: "root"),
              FileManager.default.fileExists(atPath: saved) else { return }
        select(root: saved)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "走査"
        if panel.runModal() == .OK, let url = panel.url { select(root: url.path) }
    }

    func select(root path: String) {
        guard !isScanning, let engine else {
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
        verdicts = [:]
        cart = []
        report = GrowthReport()
        isScanning = true
        status = "前回の結果を読み込んでいます"
        Task {
            let previous = await Task.detached { engine.previous(root: path) }.value
            if let previous { show(previous) }
            isScanning = false
            refresh()
        }
    }

    func refresh(forceFull: Bool = false) {
        guard let root, let engine, !isScanning else { return }
        isScanning = true
        progress = nil
        status = tree == nil ? "走査しています" : "変化を調べています"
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
                    status = "走査を中止しました"
                    return
                }
                show(result.tree)
                let seconds = String(format: "%.1f秒", result.duration)
                switch result.mode {
                case .full: status = "全体を走査しました(\(seconds))"
                case .incremental(let count): status = "\(count)か所の変化を反映しました(\(seconds))"
                }
                await updateReport()
            } catch {
                message = "走査できませんでした: \(error)"
                status = ""
            }
        }
    }

    func cancelScan() { box.cancel() }

    private func updateReport() async {
        guard let tree, let store else { return }
        let rules = rules
        report = await Task.detached {
            let catalog = AppCatalog()
            let installed = catalog.installedIDs()
            return (try? Growth.report(tree: tree, store: store, rules: rules, isOrphan: { path in
                guard let id = AppCatalog.ownerID(of: path), !id.hasPrefix("com.apple.") else { return false }
                return !installed.contains(id)
                    && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil
            })) ?? GrowthReport()
        }.value
    }

    /// 新しい木に差し替える。表示中の場所は保つ
    private func show(_ newTree: DirNode) {
        var path = current?.path
        tree = newTree
        listed = [:]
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

    /// フォルダの色の番号
    func colorIndex(_ path: String) -> Int {
        let key = anchor(path)
        if folderColors[key] == nil { assign([key]) }
        return folderColors[key] ?? 0
    }

    // MARK: - 移動と選択

    func open(_ node: DirNode, keepSelection: Bool = false) {
        current = node
        items = Items.children(of: node, listFiles: true)
        if !keepSelection { selection = [] }
    }

    func contents(of node: DirNode) -> [Item] {
        let path = node.path
        if let cached = listed[path] { return cached }
        let found = Items.children(of: node, listFiles: true)
        listed[path] = found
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
        let trash = trash
        let result = await Task.detached { trash.remove(targets, permanently: permanently) }.value
        let removed = Set(result.removed.map(\.path))
        cart.removeAll { removed.contains($0.path) }
        selection.subtract(removed)
        estimate()

        var lines = ["\(result.removed.count)項目を\(permanently ? "削除しました" : "ゴミ箱に入れました")"]
        if permanently {
            lines.append("増えた空き容量: \(ByteFormat.string(result.freed))")
        } else if !result.removed.isEmpty {
            lines.append("ゴミ箱を空にするまで、空き容量は増えません")
        }
        lines += result.failed.prefix(5).map { "\($0.item.path): \($0.reason)" }
        lines += result.runningAgents.map { "ジョブ \($0) は停止できませんでした" }
        if result.changed.isEmpty {
            message = lines.joined(separator: "\n")
        } else {
            changed = (result.changed, permanently)
        }
        refresh()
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
