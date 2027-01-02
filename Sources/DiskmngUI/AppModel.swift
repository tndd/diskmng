import AppKit
import DiskmngCore
import Observation
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "概要", disk = "ディスク", files = "大きなファイル", apps = "アプリ", growth = "増加", settings = "設定"
    var id: String { rawValue }
    /// 左の細い柱に出す短い名前
    var short: String {
        self == .files ? "ファイル" : rawValue
    }
}

/// 起動時に開く画面の選択肢
enum StartSection: String, CaseIterable, Identifiable {
    case overview, disk, files, apps, growth, last
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "概要"
        case .disk: "ディスク"
        case .files: "大きなファイル"
        case .apps: "アプリ"
        case .growth: "増加"
        case .last: "前回閉じた画面"
        }
    }
}

/// 起動時のデフォルトスキャン先
enum DefaultScanTarget: String, CaseIterable, Identifiable {
    case last, dataVolume, home, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .last: "前回と同じ場所"
        case .dataVolume: "ディスク全体"
        case .home: "ホーム"
        case .custom: "指定したフォルダ"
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

/// 画面に出す状態。走査は AppModel+Scan、削除は AppModel+Removal、アプリは AppLibrary に分ける
@MainActor @Observable
final class AppModel {
    var theme = Theme.standard {
        didSet { defaults.set(theme.rawValue, forKey: "theme") }
    }
    var appearance = Appearance.system {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            appearance.apply()
        }
    }
    var scanOnLaunch = false {
        didSet { defaults.set(scanOnLaunch, forKey: "scanOnLaunch") }
    }
    var startSection = StartSection.overview {
        didSet { defaults.set(startSection.rawValue, forKey: "startSection") }
    }
    var defaultScanTarget = DefaultScanTarget.last {
        didSet { defaults.set(defaultScanTarget.rawValue, forKey: "defaultScanTarget") }
    }
    var customScanRoot: String? {
        didSet { defaults.set(customScanRoot, forKey: "customScanRoot") }
    }

    // MARK: 画面ごとの表示の初期値。画面で選び直した分は、その起動の間だけ効く

    var defaultMode = ViewMode.treemap {
        didSet { defaults.set(defaultMode.rawValue, forKey: "defaultMode"); mode = defaultMode }
    }
    var defaultFileOrder = FileFilter.Order.size {
        didSet { defaults.set(defaultFileOrder.rawValue, forKey: "defaultFileOrder"); fileFilter.order = defaultFileOrder }
    }
    var defaultAppOrder = AppsView.Order.size {
        didSet { defaults.set(defaultAppOrder.rawValue, forKey: "defaultAppOrder"); appOrder = defaultAppOrder }
    }
    var defaultGrowthSpan = GrowthSpan.week {
        didSet { defaults.set(defaultGrowthSpan.rawValue, forKey: "defaultGrowthSpan"); growthSpan = defaultGrowthSpan }
    }

    // MARK: 表示

    var section: Section = .overview {
        didSet {
            if section != .settings {
                defaults.set(section.rawValue, forKey: "lastSection")
            }
        }
    }
    var mode: ViewMode = .treemap
    var appOrder = AppsView.Order.size
    var growthSpan = GrowthSpan.week
    var colorMode: ColorMode = .branch
    /// ⌘K の検索を開いているか
    var isSearching = false
    var message: String?

    // MARK: 走査の結果

    var root: String?
    var tree: DirNode?
    var volume: VolumeInfo?
    var lastScan: Date?
    var report = GrowthReport() { didSet { contentVersion += 1 } }
    /// 一覧の行に出すものが変わるたびに増える。行を作り直すかどうかの目印
    private(set) var contentVersion = 0
    /// 概要の一行。起動した時は前回のものを先に出し、後から割り込んで一覧を押し下げないようにする
    var changeNote: ChangeNote?
    /// 概要に出す候補と、選んでいる場所。削除や再スキャンの後も選択を保つ
    var candidates: [Candidate]?
    var picked = Set<String>()
    var largeFiles: [LargeFile]?
    var fileFilter = FileFilter()
    var fileSelection = Set<String>()
    let library: AppLibrary

    // MARK: 走査の途中

    var isScanning = false
    /// 前回の結果を読み込んでいる間
    var isLoading = false
    /// 前回の対象を選び終えたか。それまでは、初回の画面を一瞬でも出さない
    var hasStarted = false
    var progress: ScanProgress?
    var status = ""
    @ObservationIgnored var box = ScannerBox()

    // MARK: 「ディスク」の画面

    private(set) var current: DirNode?
    /// 表示中のフォルダ直下(ファイルも含む)
    private(set) var items: [Item] = []
    var selection = Set<String>() {
        didSet {
            if anchor.map(selection.contains) != true { anchor = selection.first }
        }
    }
    /// 最後に選んだもの。選択から外れていれば使わない(selected で読む)
    @ObservationIgnored private var anchor: String?
    /// リストの並べ方
    var listOrder = ListOrder.size
    /// 右の情報を出しているか
    var showsInspector = true {
        didSet { defaults.set(showsInspector, forKey: "inspector") }
    }
    /// リストで、一番左の列(current)から順に開いたフォルダ
    private(set) var columns: [String] = []
    private var history = PlaceHistory()
    /// 直前に見ていたフォルダ。図で上へ戻る時に、そこから広がるように動かす
    @ObservationIgnored private(set) var cameFrom = ""
    /// 読んだフォルダの中身。マウスを動かすたびに読み直さないようにする
    @ObservationIgnored private var listed: [String: [Item]] = [:]
    @ObservationIgnored private var listing = Set<String>()
    /// 裏で読んだ中身が届いたことを、画面に知らせる
    private var listedCount = 0
    @ObservationIgnored private var outlined: [ObjectIdentifier: [Item]] = [:]
    @ObservationIgnored private var verdicts: [String: Verdict] = [:]

    // MARK: 削除

    /// 実行中の削除
    var removing: RemovalProgress?
    var lastRemoval: Removal?
    /// 中身が変わっていたので止めた項目。確認が取れたら削除する
    var changed: (items: [CartItem], permanently: Bool)?
    /// ゴミ箱の中身の大きさ。読めない場合は nil
    var trashSize: Int64? {
        didSet { defaults.set(trashSize, forKey: "trashSize") }
    }
    var confirmsEmptying = false
    /// ゴミ箱を空にして増えた空き容量。お知らせを閉じるまで残す
    var emptied: Int64?
    /// お知らせを出すたびに増える。しばらくしたら小さくするための目印
    var noticeCount = 0

    let rules = SafetyRules()
    let store: Store?
    let engine: Engine?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let colors: FolderPalette

    /// テストでは、記録を持たず、設定をメモリの上だけに置く
    init(defaults: UserDefaults = .standard, store: Store? = try? Store()) {
        self.defaults = defaults
        self.store = store
        engine = store.map { Engine(store: $0) }
        colors = FolderPalette(home: rules.home, defaults: defaults)
        library = AppLibrary(defaults: defaults)
        // 保存した値を読むだけなので didSet を通さない(外観の適用は start で行う)
        _theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .standard
        _appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        _scanOnLaunch = defaults.bool(forKey: "scanOnLaunch")
        _startSection = StartSection(rawValue: defaults.string(forKey: "startSection") ?? "") ?? .overview
        _defaultScanTarget = DefaultScanTarget(rawValue: defaults.string(forKey: "defaultScanTarget") ?? "") ?? .last
        _customScanRoot = defaults.string(forKey: "customScanRoot")
        _defaultMode = ViewMode(rawValue: defaults.string(forKey: "defaultMode") ?? "") ?? .treemap
        _defaultFileOrder = FileFilter.Order(rawValue: defaults.string(forKey: "defaultFileOrder") ?? "") ?? .size
        _defaultAppOrder = AppsView.Order(rawValue: defaults.string(forKey: "defaultAppOrder") ?? "") ?? .size
        _defaultGrowthSpan = GrowthSpan(rawValue: defaults.string(forKey: "defaultGrowthSpan") ?? "") ?? .week
        _mode = defaultMode
        _fileFilter = FileFilter(order: defaultFileOrder)
        _appOrder = defaultAppOrder
        _growthSpan = defaultGrowthSpan
        _showsInspector = defaults.object(forKey: "inspector") as? Bool ?? true
        _trashSize = defaults.object(forKey: "trashSize") as? Int64
        Listing.disableMaterialization()
    }

    /// 終わるまで、走査や別の削除を始められない
    var isBusy: Bool { isScanning || isLoading || removing != nil }

    var hasFullDiskAccess: Bool {
        // このファイルはフルディスクアクセスがないと開けない
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = Darwin.open(path, O_RDONLY)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    /// 対象を変える時に、前の対象の表示を片付ける
    func clearScreen() {
        current = nil
        items = []
        selection = []
        columns = []
        history = PlaceHistory()
        cameFrom = ""
        forgetListings()
    }

    private func forgetListings() {
        listed = [:]
        listing = []
        outlined = [:]
        verdicts = [:]
        contentVersion += 1
    }

    /// 新しい木に差し替える。表示中の場所は保つ
    func show(_ newTree: DirNode) {
        var path = current?.path
        let old = tree
        tree = newTree
        forgetListings()
        volume = VolumeInfo(path: newTree.path)
        colors.prepare(newTree)
        var node: DirNode?
        while node == nil, let candidate = path, candidate.count > newTree.path.count {
            node = newTree.node(at: candidate)
            path = (candidate as NSString).deletingLastPathComponent
        }
        current = node ?? newTree
        items = contents(of: node ?? newTree)
        columns = Array(columns.prefix { newTree.node(at: $0) != nil })
        history.prune { newTree.node(at: $0) != nil }
        discard(old)
    }

    /// 数十万個のフォルダを手放すのは遅いので、画面を止めないように裏で行う
    func discard(_ old: DirNode?) {
        guard let old else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(1))
            withExtendedLifetime(old) {}
        }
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

    // MARK: - 移動と選択

    func open(_ node: DirNode) {
        remember(Place(folder: node.path))
        display(node)
    }

    /// 図で飛び越えた親も履歴に残す。列を持つのは出発点だけ。
    func enter(_ node: DirNode) {
        guard mode != .list, let current else { return open(node) }
        var parents: [Place] = []
        var ancestor = node.parent
        while let folder = ancestor, folder !== current {
            parents.append(Place(folder: folder.path))
            ancestor = folder.parent
        }
        guard ancestor === current else { return open(node) }
        let destination = Place(folder: node.path)
        remember(destination)
        for parent in parents.reversed() { history.leave(parent, for: destination) }
        display(node)
    }

    /// 履歴の記録と復元のどちらでも、表示の更新は一度だけ行う。
    private func display(_ node: DirNode, columns: [String] = []) {
        cameFrom = current?.path ?? ""
        current = node
        items = contents(of: node)
        self.columns = columns
        selection = []
    }

    private var place: Place? { current.map { Place(folder: $0.path, columns: columns) } }

    private func remember(_ next: Place) {
        if let place { history.leave(place, for: next) }
    }

    var canGoBack: Bool { place.map { history.canGoBack(from: $0, ignoringColumns: mode != .list) } ?? false }

    /// 直前に見ていた場所へ戻る
    func goBack() {
        guard let place, let tree,
              let previous = history.back(from: place, ignoringColumns: mode != .list,
                                            exists: { tree.node(at: $0) != nil }),
              let node = tree.node(at: previous.folder) else { return }
        display(node, columns: previous.columns)
        // 戻る前にいたフォルダを選んだ状態にする。図には列がないので、列の先のフォルダは選ばない
        let opened = mode == .list ? columns.last : nil
        if let id = opened ?? items.first(where: { $0.id == place.folder })?.id { pick(id) }
    }

    /// リストで開くフォルダの並びを変える。矢印キーで隣へ移るだけの時は、履歴に残さない
    func showColumns(_ next: [String], record: Bool = true) {
        guard let current else { return }
        let next = Place.linked(next, from: current.path)
        if record { remember(Place(folder: current.path, columns: next)) }
        columns = next
    }

    /// 矢印キーと return の対象で、⇧ で選ぶ範囲の起点
    var selected: String? {
        anchor
    }

    /// 1つだけを選ぶ
    func pick(_ id: String) {
        anchor = id
        selection = [id]
    }

    /// ⌘クリックで、選ぶものを増やしたり減らしたりする
    func toggleSelection(_ id: String) {
        if selection.remove(id) == nil {
            selection.insert(id)
            anchor = id
        }
    }

    /// folder の中身が今の画面に出ているか
    func isShowing(_ folder: String) -> Bool {
        current?.path == folder || mode == .list && columns.contains(folder)
    }

    /// 図とリストで共通の1回クリック。1つを選び直したら true。
    /// ダブルクリックで中へ移った後にも動くので、folder がもう出ていなければ何もしない。
    /// 選ぶと、見えていないのに消す対象になる
    func click(_ id: String, in folder: String, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags,
               range: () -> [String]? = { nil }) -> Bool {
        guard isShowing(folder) else { return false }
        if modifiers.contains(.command) {
            toggleSelection(id)
            return false
        }
        if modifiers.contains(.shift), let paths = range() {
            selection.formUnion(paths)
            return false
        }
        pick(id)
        return true
    }

    /// フォルダの中身。ファイルが多い時は、まず大きいものだけを返し、残りは裏で読む
    func contents(of node: DirNode) -> [Item] {
        _ = listedCount
        let path = node.path
        if let cached = listed[path] { return cached }
        if node.ownFiles <= 300 {
            let found = Items.children(of: node, listFiles: true)
            listed[path] = found
            return found
        }
        if listing.insert(path).inserted {
            let tree = tree
            Task {
                let found = await Task.detached { Items.children(of: node, listFiles: true) }.value
                guard self.tree === tree else { return }
                listed[path] = found
                listedCount += 1
                contentVersion += 1
                if current === node { items = found }
            }
        }
        return outline(of: node)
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
            let opened = columns
            open(parent)
            if let child {
                // リストでは、開いていた列をそのまま残す
                columns = mode == .list ? [child] + opened : []
                pick(child)
            }
        }
    }

    func reveal(path: String) {
        guard let tree else { return }
        var folder = path
        while folder.count > tree.path.count {
            folder = (folder as NSString).deletingLastPathComponent
            if let node = tree.node(at: folder) {
                open(node)
                pick(path)
                section = .disk
                return
            }
        }
    }

    func item(at path: String) -> Item? {
        if let item = items.first(where: { $0.id == path }) { return item }
        if let folder = Items.summarized(by: path) {
            return tree?.node(at: folder).flatMap { node in
                Items.limited(contents(of: node), in: folder, to: FileListView.limit).first { $0.id == path }
            }
        }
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

    func showInFinder(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }
}
