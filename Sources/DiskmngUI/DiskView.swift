import DiskmngCore
import QuickLook
import SwiftUI

struct DiskView: View {
    @Environment(AppModel.self) private var model
    @State private var preview: URL?
    /// 上の段が狭いので、メニューを記号だけにしているか
    @State private var narrow = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                breadcrumb
                switch model.mode {
                case .treemap: TreemapView()
                case .sunburst: SunburstView()
                case .list: FileListView()
                }
            }
            if model.showsInspector {
                Divider()
                VStack(spacing: 0) {
                    InspectorView(preview: $preview).frame(maxHeight: .infinity)
                    InspectorActions()
                }
                .frame(width: 260)
            }
        }
        .onKeyPress(.space) {
            guard let path = model.selection.first.flatMap({ model.item(at: $0) })?.path else { return .ignored }
            preview = URL(fileURLWithPath: path)
            return .handled
        }
        .quickLookPreview($preview)
    }

    /// パスに出すフォルダ。リストでは、開いている列の先まで伸ばす
    private var chain: [DirNode] {
        var chain: [DirNode] = []
        var node = model.current
        while let n = node {
            chain.insert(n, at: 0)
            node = n.parent
        }
        if model.mode == .list { chain += model.columns.compactMap { model.tree?.node(at: $0) } }
        return chain
    }

    /// パスの項目を押した時。列の中のフォルダなら、そこまでの列を残す
    private func jump(to node: DirNode) {
        if model.mode == .list, let index = model.columns.firstIndex(of: node.path) {
            model.pick(node.path)
            model.showColumns(Array(model.columns.prefix(index + 1)))
        } else {
            model.open(node)
        }
    }

    /// 「戻る」とパスを1つの枠にまとめる
    private var pathBar: some View {
        let chain = chain
        let crumbs = HStack(spacing: 4) {
            ForEach(chain, id: \.path) { node in
                let last = node === chain.last
                if node.parent != nil {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                Button(node.parent == nil ? Paths.display(node.name) : node.name) {
                    withAnimation(soft()) { jump(to: node) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(last ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                .fontWeight(last ? .medium : .regular)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        return HStack(spacing: 0) {
            Button("戻る", systemImage: "chevron.left") { withAnimation(soft()) { model.goBack() } }
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .frame(width: 30, height: 28).contentShape(Rectangle())
                .foregroundStyle(model.canGoBack ? .primary : .tertiary)
                .disabled(!model.canGoBack).help("戻る (⌘[)")
                .probed("back")
            Divider().frame(height: 16)
            // 入りきらない時だけ横に送れるようにして、深い方を見せる
            ViewThatFits(in: .horizontal) {
                crumbs.fixedSize()
                ScrollView(.horizontal) { crumbs }
                    .scrollIndicators(.never)
                    .defaultScrollAnchor(.trailing)
            }
        }
        .frame(height: 28)
        .background(.primary.opacity(0.05), in: Capsule())
        .clipShape(Capsule())
    }

    private var breadcrumb: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            PillPicker(selection: $model.mode, options: [(.treemap, "マップ"), (.sunburst, "円"), (.list, "リスト")])
            pathBar
            Spacer()
            if model.mode == .treemap {
                if !model.unfolded.isEmpty { Button("展開を閉じる") { model.unfolded = [] } }
            }
            if model.mode == .list {
                Menu {
                    Picker("並べ方", selection: $model.listOrder) {
                        ForEach(ListOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    menuLabel("並び: \(model.listOrder.rawValue)", symbol: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            Menu {
                Picker("色分け", selection: $model.colorMode) {
                    ForEach(ColorMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                menuLabel("色: \(model.colorMode.rawValue)", symbol: "paintpalette")
            }
            .menuStyle(.borderlessButton).fixedSize()
            // パスの末尾のフォルダの大きさ
            Text(ByteFormat.string(chain.last?.size ?? 0)).monospacedDigit().bold().fixedSize()
            Button("情報", systemImage: "sidebar.trailing") { model.showsInspector.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("右の情報を出すか隠す")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onGeometryChange(for: Bool.self) { $0.size.width < 720 } action: { narrow = $0 }
    }

    /// 狭い時は記号だけにして、パスの場所を空ける
    @ViewBuilder private func menuLabel(_ title: String, symbol: String) -> some View {
        if narrow && model.mode == .list {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).help(title)
        } else {
            Text(title)
        }
    }
}

/// 図とリストで共通のコンテキストメニュー
struct ItemMenu: View {
    @Environment(AppModel.self) private var model
    let paths: [String]

    var body: some View {
        if !paths.isEmpty {
            if paths.count == 1, let node = model.tree?.node(at: paths[0]) {
                Button("中へ移動", systemImage: "arrow.down.right") { model.open(node); model.section = .disk }
            }
            Button("ゴミ箱に入れる", systemImage: "trash") { model.moveToTrash(paths) }.disabled(model.isBusy)
            Button("Finder で表示", systemImage: "folder") { model.showInFinder(paths) }
        }
    }
}

extension AppModel {
    /// 場所で色分けする時は、フォルダだけに色を付け、ファイルはグレーにする
    func fill(for item: Item, depth: Int) -> Fill {
        if item.kind == .rest { return Palette.rest(depth: depth) }
        switch colorMode {
        case .branch:
            return item.kind == .folder ? Palette.branch(colors.index(item.path), theme: theme, depth: depth)
                : Palette.rest(depth: depth)
        case .safety: return Palette.safetyFill(verdict(item.path).level, depth: depth)
        case .growth: return Palette.growthFill(report.perDay(item.path), depth: depth)
        }
    }

    /// 図を読み上げる時の説明
    func spoken(_ item: Item) -> String {
        var text = "\(item.name)、\(ByteFormat.string(item.size))"
        if item.kind == .folder { text += "、フォルダ" }
        if item.kind != .rest { text += "、\(verdict(item.path).level.rawValue)" }
        return text
    }

    /// 図でのクリック。フォルダはダブルクリックで中に入る
    func activate(_ path: String) {
        if let node = items.first(where: { $0.id == path })?.node ?? tree?.node(at: path) { open(node) }
    }
}

/// 図を矢印キーでたどる。↑↓ は前後、← は親、→ は子、return はフォルダに入る
struct DiagramKeys: ViewModifier {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    let items: [(id: String, depth: Int)]
    /// ← と → で展開を切り替える図だけが指定する。切り替えた場合は true
    var toggle: (Bool) -> Bool = { _ in false }

    private func move(_ direction: DiagramNavigation.Move) -> KeyPress.Result {
        if let id = DiagramNavigation.move(direction, from: model.selected, in: items) {
            model.pick(id)
        }
        return .handled
    }

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onKeyPress(.upArrow) { move(.previous) }
            .onKeyPress(.downArrow) { move(.next) }
            .onKeyPress(.leftArrow) { toggle(false) ? .handled : move(.parent) }
            .onKeyPress(.rightArrow) { toggle(true) ? .handled : move(.child) }
            .onKeyPress(.return) {
                guard let path = model.selected else { return .ignored }
                model.activate(path)
                return .handled
            }
    }
}

struct TreemapView: View {
    @Environment(AppModel.self) private var model
    /// 本体の body では読まない。読むと、マウスを動かすたびに図の全部を描き直す
    @State private var hover = Hover()
    @State private var cache = CellCache()
    /// 直前のクリック。ダブルクリックなら、1回目の展開を取り消してそのフォルダへ移る
    @State private var lastClick: (id: String, point: CGPoint, time: Date, unfolded: Set<String>)?

    /// キーボードでの展開と折りたたみ
    private func toggle(_ open: Bool, cells: [Cell]) -> Bool {
        guard let cell = cells.first(where: { model.selection.contains($0.item.id) }), cell.item.node != nil
        else { return false }
        if open {
            guard !cell.open, fits(cell.rect) else { return false }
            model.unfolded.insert(cell.item.id)
            return true
        }
        return model.unfolded.remove(cell.item.id) != nil
    }

    /// 変わった時に図を動かすもの。ウィンドウの大きさは含めない
    private struct Key: Equatable {
        var tree: ObjectIdentifier?
        var folder: String
        var unfolded: Set<String>
        var count: Int
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = ShapeMotion<Key, CGRect>()
    @State private var moving = false
    /// 前に見ていたフォルダ。上へ戻る時に、そこから広がるように動かす
    @State private var origin = ""

    /// 途中の位置。前から見えていた枠はそこから、新しい枠は入ったフォルダの場所から広げる
    private func shapes(_ cells: [Cell], size: CGSize, step: (progress: Double, from: [String: CGRect]),
                        folder: String) -> [CGRect] {
        guard step.progress < 1 else { return cells.map(\.rect) }
        let whole = CGRect(origin: .zero, size: size)
        func map(_ rect: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
            let x = b.width / max(1, a.width), y = b.height / max(1, a.height)
            return CGRect(x: b.minX + (rect.minX - a.minX) * x, y: b.minY + (rect.minY - a.minY) * y,
                          width: rect.width * x, height: rect.height * y)
        }
        let entered = step.from[folder], left = cells.first { $0.item.id == origin }?.rect
        return cells.map { cell in
            let start: CGRect = if let old = step.from[cell.item.id] { old }
                else if let entered { map(cell.rect, from: whole, to: entered) }
                else if let left { map(cell.rect, from: left, to: whole) }
                else { cell.rect.insetBy(dx: cell.rect.width * 0.08, dy: cell.rect.height * 0.08) }
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * step.progress }
            return CGRect(x: mix(start.minX, cell.rect.minX), y: mix(start.minY, cell.rect.minY),
                          width: mix(start.width, cell.rect.width), height: mix(start.height, cell.rect.height))
        }
    }

    @Observable fileprivate final class Hover {
        var id: String?
    }

    fileprivate struct Cell {
        var item: Item
        var rect: CGRect
        var depth: Int
        var open: Bool
        var fill: Fill
        /// 容量の文字。作るのが遅いので、描くたびには作らない
        var detail: String

        /// 名前を出せる大きさか
        var hasLabel: Bool { rect.width > 46 && rect.height > 18 }
    }

    /// 枠の左上に出す名前と容量。入らなければ容量を省く
    private struct CellLabel: View {
        let cell: Cell

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(cell.item.name).font(.caption).bold()
                if cell.rect.height > 34 { Text(cell.detail).font(.caption2) }
            }
            .foregroundStyle(cell.open ? .primary : cell.fill.ink)
            .lineLimit(1)
            .fixedSize()
        }
    }

    /// 枠の並びを、中身か大きさか色分けが変わるまで使い回す
    @MainActor fileprivate final class CellCache {
        struct Key: Equatable {
            var folder: String
            var size: CGSize
            var unfolded: Set<String>
            var colorMode: ColorMode
            var theme: Theme
            var version: Int
        }
        private var key: Key?
        private var cells: [Cell] = []

        func cells(_ key: Key, make: () -> [Cell]) -> [Cell] {
            if key != self.key {
                cells = make()
                self.key = key
            }
            return cells
        }
    }

    /// 展開した中身を入れられる大きさか
    private func fits(_ rect: CGRect) -> Bool { rect.width > 40 && rect.height > 48 }

    /// 一番上の階層は大きければ自動で、それより下はクリックしたものを展開する
    private func cells(in size: CGSize) -> [Cell] {
        let key = CellCache.Key(folder: model.current?.path ?? "", size: size, unfolded: model.unfolded,
                                colorMode: model.colorMode, theme: model.theme, version: model.contentVersion)
        return cache.cells(key) { layout(in: size) }
    }

    private func layout(in size: CGSize) -> [Cell] {
        var result: [Cell] = []
        func place(_ items: [Item], in area: CGRect, depth: Int) {
            let shown = Array(items.prefix(depth == 0 ? 200 : 80))
            let rects = Treemap.layout(shown.map { Double($0.size) }, in: area)
            for (item, rect) in zip(shown, rects) where rect.width > 3 && rect.height > 3 {
                let asked = model.unfolded.contains(item.id)
                // 1つのフォルダが大半を占めていても中が見えるように、広い枠は続けて展開する
                let automatic = depth == 0 ? rect.width > 70 && rect.height > 60
                    : depth < 4 && rect.width > 150 && rect.height > 110
                let open = item.node != nil && fits(rect) && (asked || automatic)
                result.append(Cell(item: item, rect: rect, depth: depth, open: open,
                                   fill: model.fill(for: item, depth: 0), detail: ByteFormat.string(item.size)))
                guard open, let node = item.node else { continue }
                // 上の帯は名前を出し、クリックで閉じる場所にする
                let header: CGFloat = rect.height > 80 ? 36 : 20
                let inner = CGRect(x: rect.minX + 4, y: rect.minY + header,
                                   width: rect.width - 8, height: rect.height - header - 4)
                let children = asked ? model.contents(of: node) : model.outline(of: node)
                place(children, in: inner, depth: depth + 1)
            }
        }
        place(model.items, in: CGRect(origin: .zero, size: size), depth: 0)
        return result
    }

    /// クリックで展開と折りたたみ。展開するには小さいフォルダは、そのフォルダへ移動する
    private func click(at point: CGPoint, cells: [Cell], folder: String) {
        if let last = lastClick, -last.time.timeIntervalSinceNow < NSEvent.doubleClickInterval,
           hypot(point.x - last.point.x, point.y - last.point.y) < 6 {
            lastClick = nil
            model.unfolded = last.unfolded
            model.activate(last.id)
            return
        }
        guard let cell = cells.last(where: { $0.rect.contains(point) }) else { return }
        let unfolded = model.unfolded
        guard model.click(cell.item.id, in: folder) else { return }
        lastClick = (cell.item.id, point, Date(), unfolded)
        guard cell.item.node != nil else { return }
        if model.unfolded.remove(cell.item.id) != nil { return }
        if cell.open { return }
        if fits(cell.rect) {
            model.unfolded.insert(cell.item.id)
        } else {
            model.activate(cell.item.id)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let cells = cells(in: geometry.size), folder = model.current?.path ?? ""
            let key = Key(tree: model.tree.map(ObjectIdentifier.init), folder: folder, unfolded: model.unfolded,
                          count: cells.count)
            TimelineView(.animation(paused: !moving)) { timeline in
                Canvas { context, size in
                    // 止まっている間の時計は進まないので、時刻は step の中で測る
                    _ = timeline.date
                    let step = motion.step(key, still: reduceMotion)
                    let rects = shapes(cells, size: size, step: step, folder: folder)
                    motion.drawn(Dictionary(zip(cells.map(\.item.id), rects), uniquingKeysWith: { a, _ in a }))
                    for (cell, rect) in zip(cells, rects) {
                        let fill = cell.fill
                        var layer = context
                        // 新しく現れた枠は、広がりながら濃くする
                        if step.progress < 1, step.from[cell.item.id] == nil { layer.opacity = step.progress }
                        // 中身を見せている枠は薄く、中身は濃く塗る
                        layer.fill(cellPath(rect, depth: cell.depth),
                                   with: .color(cell.open ? fill.color.opacity(0.16) : fill.color))
                        guard cell.hasLabel, rect.width > 24, rect.height > 14,
                              let label = context.resolveSymbol(id: cell.item.id) else { continue }
                        layer.clip(to: Path(rect.insetBy(dx: 4, dy: 2)))
                        layer.draw(label, at: CGPoint(x: rect.minX + 8, y: rect.minY + 5), anchor: .topLeading)
                    }
                } symbols: {
                    // 文字を組むのは遅いので、枠が変わった時に1回だけ組み、動かす間は使い回す
                    ForEach(cells.filter(\.hasLabel), id: \.item.id) { CellLabel(cell: $0).tag($0.item.id) }
                }
            }
            .overlay { Marks(cells: cells, hover: hover, motion: motion, moving: moving) }
            .task(id: key) {
                // 動いている間だけ描き続ける
                guard !reduceMotion else { return }
                moving = true
                try? await Task.sleep(for: .seconds(ShapeMotion<Key, CGRect>.duration + 0.05))
                guard !Task.isCancelled else { return }
                moving = false
                origin = folder
            }
            .accessibilityChildren {
                ForEach(cells, id: \.item.id) { cell in
                    Button(model.spoken(cell.item)) {
                        model.pick(cell.item.id)
                        if cell.item.node != nil { model.activate(cell.item.id) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    let id = cells.last { $0.rect.contains(point) }?.item.id
                    if hover.id != id { hover.id = id }
                }
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { click(at: $0.location, cells: cells, folder: folder) })
            .contextMenu { HoverMenu(hover: hover) }
            .probed("treemap")
            .modifier(DiagramKeys(items: cells.map { ($0.item.id, $0.depth) }) { toggle($0, cells: cells) })
        }
        .padding([.horizontal, .bottom], 10)
        .accessibilityLabel("ツリーマップの図")
    }

    /// 選択とポインタの枠。図の本体の上に重ね、これだけを描き直す
    private struct Marks: View {
        let cells: [Cell]
        let hover: Hover
        let motion: ShapeMotion<Key, CGRect>
        let moving: Bool
        @Environment(AppModel.self) private var model

        var body: some View {
            let selection = model.selection, hovered = hover.id
            TimelineView(.animation(paused: !moving)) { timeline in
                Canvas { context, _ in
                    _ = timeline.date
                    for cell in cells {
                        let selected = selection.contains(cell.item.id)
                        guard selected || hovered == cell.item.id else { continue }
                        // 動いている間は、本体が最後に描いた位置に合わせる
                        let rect = moving ? motion.last[cell.item.id] ?? cell.rect : cell.rect
                        context.stroke(cellPath(rect, depth: cell.depth),
                                       with: .color(.primary.opacity(selected ? 1 : 0.5)), lineWidth: selected ? 3 : 1.5)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private struct HoverMenu: View {
        let hover: Hover
        var body: some View { ItemMenu(paths: hover.id.map { [$0] } ?? []) }
    }
}

struct SunburstView: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: String?

    private static let depth = 4

    private struct Key: Equatable {
        var tree: ObjectIdentifier?
        var folder: String
    }
    /// 扇形の範囲と、輪の段
    private struct Shape {
        var start: Double
        var end: Double
        var depth: Double
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = ShapeMotion<Key, Shape>()
    @State private var moving = false

    private func radii(_ depth: Double, radius: CGFloat) -> (CGFloat, CGFloat) {
        let hole = radius * 0.28
        let ring = (radius - hole) / CGFloat(Self.depth)
        return (hole + ring * max(0, depth), hole + ring * max(0, depth + 1))
    }

    /// 途中の形。前から見えていた扇形はそこから、新しい扇形は12時の位置から開く
    private func shapes(_ arcs: [Arc], _ step: (progress: Double, from: [String: Shape])) -> [Shape] {
        arcs.map { arc in
            let from = step.from[arc.item.id] ?? Shape(start: 0, end: 0, depth: Double(arc.depth))
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * step.progress }
            return Shape(start: mix(from.start, arc.start), end: mix(from.end, arc.end),
                         depth: mix(from.depth, Double(arc.depth)))
        }
    }

    private func hit(_ point: CGPoint, arcs: [Arc], size: CGSize) -> Arc? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)
        // 12時の位置を0として時計回り
        var turn = atan2(dx, -dy) / (2 * .pi)
        if turn < 0 { turn += 1 }
        let radius = min(size.width, size.height) / 2 - 8
        return arcs.first { arc in
            let (inner, outer) = radii(Double(arc.depth), radius: radius)
            return distance >= inner && distance < outer && turn >= arc.start && turn < arc.end
        }
    }

    private func draw(_ context: GraphicsContext, size: CGSize, arcs: [Arc], shapes: [Shape], settled: Bool) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 8
        for (arc, shape) in zip(arcs, shapes) where shape.end > shape.start {
            let (inner, outer) = radii(shape.depth, radius: radius)
            let start = Angle.degrees(shape.start * 360 - 90), end = Angle.degrees(shape.end * 360 - 90)
            var path = Path()
            path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            path.closeSubpath()
            context.fill(path, with: .color(model.fill(for: arc.item, depth: arc.depth).color))
            let selected = model.selection.contains(arc.item.id)
            context.stroke(path, with: .color(selected ? .primary : Color(nsColor: .windowBackgroundColor)),
                           lineWidth: selected ? 3 : hovered == arc.item.id ? 2.5 : 1)
        }
        // 名前は、動き終わってから、入る大きさの扇形にだけ出す
        for arc in settled ? arcs : [] {
            let (inner, outer) = radii(Double(arc.depth), radius: radius)
            let middle = (inner + outer) / 2
            let length = (arc.end - arc.start) * 2 * .pi * middle
            guard length > 46, outer - inner > 18 else { continue }
            let angle = (arc.start + arc.end) * .pi
            let room = Int(min(length, (outer - inner) * 1.6) / 6.5)
            guard room >= 4 else { continue }
            var name: String = arc.item.name
            if name.count > room { name = String(name.prefix(room - 1)) + "…" }
            context.draw(Text(name).font(.caption2).foregroundStyle(model.fill(for: arc.item, depth: arc.depth).ink),
                         at: CGPoint(x: center.x + sin(angle) * middle, y: center.y - cos(angle) * middle))
        }
        let focus = arcs.first { $0.item.id == hovered }?.item
        context.draw(Text(focus?.name ?? model.current.map { ($0.parent == nil ? Paths.display($0.name) : $0.name) as NSString }?.lastPathComponent ?? "/")
            .font(.headline), at: CGPoint(x: center.x, y: center.y - 10))
        context.draw(Text(ByteFormat.string(focus?.size ?? model.current?.size ?? 0))
            .font(.title3).monospacedDigit(), at: CGPoint(x: center.x, y: center.y + 12))
    }

    var body: some View {
        let folder = model.current?.path
        let arcs = model.current.map { Sunburst.layout($0, depth: Self.depth) } ?? []
        GeometryReader { geometry in
            let key = Key(tree: model.tree.map(ObjectIdentifier.init), folder: model.current?.path ?? "")
            TimelineView(.animation(paused: !moving)) { timeline in
                Canvas { context, size in
                    // 止まっている間の時計は進まないので、時刻は step の中で測る
                    _ = timeline.date
                    let step = motion.step(key, still: reduceMotion)
                    let shapes = shapes(arcs, step)
                    motion.drawn(Dictionary(zip(arcs.map(\.item.id), shapes), uniquingKeysWith: { a, _ in a }))
                    draw(context, size: size, arcs: arcs, shapes: shapes, settled: step.progress >= 1)
                }
            }
            .task(id: key) {
                guard !reduceMotion else { return }
                moving = true
                try? await Task.sleep(for: .seconds(ShapeMotion<Key, Shape>.duration + 0.05))
                if !Task.isCancelled { moving = false }
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    hovered = hit(point, arcs: arcs, size: geometry.size)?.item.id
                }
            }
            .onTapGesture(count: 2) { point in
                if let arc = hit(point, arcs: arcs, size: geometry.size) { model.activate(arc.item.id) }
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                guard let folder, model.isShowing(folder) else { return }
                if let arc = hit(value.location, arcs: arcs, size: geometry.size) {
                    _ = model.click(arc.item.id, in: folder)
                } else {
                    // 中央をクリックすると上の階層へ
                    let dx = value.location.x - geometry.size.width / 2
                    let dy = value.location.y - geometry.size.height / 2
                    if sqrt(dx * dx + dy * dy) < (min(geometry.size.width, geometry.size.height) / 2 - 8) * 0.28 {
                        model.goUp()
                    }
                }
            })
            .contextMenu { ItemMenu(paths: hovered.map { [$0] } ?? []) }
            .accessibilityChildren {
                ForEach(arcs, id: \.item.id) { arc in
                    Button(model.spoken(arc.item)) {
                        model.pick(arc.item.id)
                        if arc.item.node != nil { model.activate(arc.item.id) }
                    }
                }
            }
            .modifier(DiagramKeys(items: arcs.map { ($0.item.id, $0.depth) }))
        }
        .probed("sunburst")
        .accessibilityLabel("サンバースト図")
    }
}

struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @Binding var preview: URL?
    @State private var reclaimable: Int64?

    /// 1日あたりの速度。記録の間が1日に満たない時は、その間の増減をそのまま出す
    private func change(_ path: String) -> String {
        if let rate = model.report.perDay(path) { return rateText(rate) }
        guard let delta = model.report.deltas[path], let interval = model.report.interval else { return "—" }
        if abs(delta) < 1_000_000 { return "±0" }
        return "\(delta > 0 ? "+" : "−")\(ByteFormat.string(abs(delta)))(\(spanText(interval)))"
    }

    var body: some View {
        // 何も選んでいない時は、表示中のフォルダの情報を出す
        if let path = model.selection.first ?? model.current?.path, let item = model.item(at: path) {
            let verdict = model.verdict(item.path)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        IconTile(symbol: item.kind == .folder ? "folder" : FileKind(name: item.name).symbol,
                                 color: model.fill(for: item, depth: 0).mark, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Paths.display(item.name)).font(.headline).textSelection(.enabled)
                            Text(ByteFormat.string(item.size)).font(.title3.bold()).monospacedDigit()
                        }
                    }
                    Text(Paths.short(item.path)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Card {
                        SafetyBadge(level: verdict.level)
                        Text(verdict.reason).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    Card {
                        LabeledContent(model.report.perDay(item.path) == nil ? "増減" : "増加速度", value: change(item.path))
                        LabeledContent("更新日", value: dateText(item.modified))
                        if let reclaimable {
                            LabeledContent("消すと空く見込み", value: ByteFormat.string(reclaimable))
                        }
                        if let owner = AppCatalog.ownerID(of: item.path) {
                            Divider()
                            Text("持ち主(推定)").font(.caption).foregroundStyle(.secondary)
                            Text(owner).font(.callout).textSelection(.enabled)
                        }
                    }
                    VStack(spacing: 8) {
                        Button { model.showInFinder([item.path]) } label: {
                            Text("Finder で表示").frame(maxWidth: .infinity)
                        }
                        Button { preview = URL(fileURLWithPath: item.path) } label: {
                            Text("プレビュー").frame(maxWidth: .infinity)
                        }
                    }
                    .controlSize(.large)
                }
                .padding(16)
            }
            .task(id: item.path) {
                // 複製(APFS クローン)は消しても空かない分がある。大きいフォルダでは調べるのに時間がかかるので出さない
                reclaimable = nil
                guard item.kind != .rest, (item.node?.files ?? 1) <= 20_000 else { return }
                let path = item.path
                let size = await Task.detached { Trash.reclaimableSize(path) }.value
                if !Task.isCancelled { reclaimable = size }
            }
        } else {
            EmptyNote(symbol: "cursorarrow.click", title: "項目を選んでください")
        }
    }
}
