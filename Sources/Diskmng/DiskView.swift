import DiskmngCore
import QuickLook
import SwiftUI

struct DiskView: View {
    @Environment(AppModel.self) private var model
    @State private var inspector = true
    @State private var preview: URL?

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            modeBar
            breadcrumb
            Divider()
            switch model.mode {
            case .treemap: TreemapView()
            case .sunburst: SunburstView()
            case .list: FileListView()
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let path = model.selection.first else { return .ignored }
            preview = URL(fileURLWithPath: path)
            return .handled
        }
        .quickLookPreview($preview)
        .inspector(isPresented: $inspector) {
            InspectorView(preview: $preview).inspectorColumnWidth(min: 220, ideal: 260)
        }
        .toolbar {
            ToolbarItem {
                Button("情報", systemImage: "sidebar.trailing") { inspector.toggle() }
            }
        }
    }

    private var modeBar: some View {
        @Bindable var model = model
        return HStack {
            Picker("表示", selection: $model.mode) {
                ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            if model.mode != .list {
                Picker("色分け", selection: $model.colorMode) {
                    ForEach(ColorMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var breadcrumb: some View {
        var chain: [DirNode] = []
        var node = model.current
        while let n = node {
            chain.insert(n, at: 0)
            node = n.parent
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(chain, id: \.path) { node in
                    if node.parent != nil { Image(systemName: "chevron.right").font(.caption2) }
                    Button(node.parent == nil ? Paths.display(node.name) : node.name) { model.open(node) }
                        .buttonStyle(.borderless)
                }
                Spacer()
                Text(ByteFormat.string(model.current?.size ?? 0)).monospacedDigit().bold()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
}

/// 図とリストで共通のコンテキストメニュー
struct ItemMenu: View {
    @Environment(AppModel.self) private var model
    let paths: [String]

    var body: some View {
        if !paths.isEmpty {
            Button("回収かごに入れる", systemImage: "basket") { model.add(paths: paths) }
            Button("Finder で表示", systemImage: "folder") { model.showInFinder(paths) }
        }
    }
}

extension AppModel {
    func color(for item: Item, branch: Int) -> Color {
        if item.kind == .rest { return .gray.opacity(0.45) }
        switch colorMode {
        case .branch: return Palette.branch(branch)
        case .safety: return Palette.safety(verdict(item.path).level).opacity(0.8)
        case .growth: return Palette.growth(report.perDay(item.path))
        }
    }

    /// 図でのクリック。フォルダはダブルクリックで中に入る
    func activate(_ path: String) {
        if let node = items.first(where: { $0.id == path })?.node ?? tree?.node(at: path) { open(node) }
    }
}

struct TreemapView: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: String?

    private struct Cell {
        var item: Item
        var rect: CGRect
        var branch: Int
        var depth: Int
        var open: Bool
    }

    /// 展開した中身を入れられる大きさか
    private func fits(_ rect: CGRect) -> Bool { rect.width > 40 && rect.height > 48 }

    /// 一番上の階層は大きければ自動で、それより下はクリックしたものを展開する
    private func cells(in size: CGSize) -> [Cell] {
        var result: [Cell] = []
        func place(_ items: [Item], in area: CGRect, depth: Int, branch: Int?) {
            let shown = Array(items.prefix(depth == 0 ? 200 : 80))
            let rects = Treemap.layout(shown.map { Double($0.size) }, in: area)
            for (index, (item, rect)) in zip(shown, rects).enumerated() where rect.width > 3 && rect.height > 3 {
                let asked = model.unfolded.contains(item.id)
                let automatic = depth == 0 && rect.width > 70 && rect.height > 60
                let open = item.node != nil && fits(rect) && (asked || automatic)
                let color = branch ?? index
                result.append(Cell(item: item, rect: rect, branch: color, depth: depth, open: open))
                guard open, let node = item.node else { continue }
                // 上の帯は名前を出し、クリックで閉じる場所にする
                let header: CGFloat = rect.height > 80 ? 36 : 20
                let inner = CGRect(x: rect.minX + 3, y: rect.minY + header,
                                   width: rect.width - 6, height: rect.height - header - 3)
                let children = asked ? model.contents(of: node) : Items.children(of: node, listFiles: false)
                place(children, in: inner, depth: depth + 1, branch: color)
            }
        }
        place(model.items, in: CGRect(origin: .zero, size: size), depth: 0, branch: nil)
        return result
    }

    /// クリックで展開と折りたたみ。展開するには小さいフォルダは、そのフォルダへ移動する
    private func click(at point: CGPoint, cells: [Cell]) {
        guard let cell = cells.last(where: { $0.rect.contains(point) }) else { return }
        model.selection = [cell.item.id]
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
            let cells = cells(in: geometry.size)
            Canvas { context, _ in
                for cell in cells {
                    let path = Path(roundedRect: cell.rect.insetBy(dx: 1, dy: 1), cornerRadius: 3)
                    context.fill(path, with: .color(model.color(for: cell.item, branch: cell.branch)))
                    if cell.depth > 0 {
                        context.fill(path, with: .color(.black.opacity(min(0.4, 0.14 * Double(cell.depth)))))
                        context.stroke(path, with: .color(.white.opacity(0.2)), lineWidth: 0.5)
                    }
                    drawLabel(context, cell.item.name, ByteFormat.string(cell.item.size), in: cell.rect)
                }
                // 選択の枠は、中身の上に描く
                for cell in cells {
                    let path = Path(roundedRect: cell.rect.insetBy(dx: 1, dy: 1), cornerRadius: 3)
                    if model.selection.contains(cell.item.id) {
                        context.stroke(path, with: .color(.primary), lineWidth: 3)
                    } else if hovered == cell.item.id {
                        context.stroke(path, with: .color(.white), lineWidth: 1.5)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    hovered = cells.last { $0.rect.contains(point) }?.item.id
                }
            }
            .onTapGesture(count: 2) { if let hovered { model.activate(hovered) } }
            .simultaneousGesture(SpatialTapGesture().onEnded { click(at: $0.location, cells: cells) })
            .contextMenu { ItemMenu(paths: hovered.map { [$0] } ?? []) }
        }
        .padding(8)
        .help("クリックで中身を展開、ダブルクリックでそのフォルダへ移動")
        .accessibilityLabel("ツリーマップの図。詳しい操作はリスト表示を使ってください")
    }
}

struct SunburstView: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: String?

    private static let depth = 4

    private func radii(_ arc: Arc, radius: CGFloat) -> (CGFloat, CGFloat) {
        let hole = radius * 0.28
        let ring = (radius - hole) / CGFloat(Self.depth)
        return (hole + ring * CGFloat(arc.depth), hole + ring * CGFloat(arc.depth + 1))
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
            let (inner, outer) = radii(arc, radius: radius)
            return distance >= inner && distance < outer && turn >= arc.start && turn < arc.end
        }
    }

    var body: some View {
        let arcs = model.current.map { Sunburst.layout($0, depth: Self.depth) } ?? []
        GeometryReader { geometry in
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 8
                for arc in arcs {
                    let (inner, outer) = radii(arc, radius: radius)
                    let start = Angle.degrees(arc.start * 360 - 90), end = Angle.degrees(arc.end * 360 - 90)
                    var path = Path()
                    path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
                    path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
                    path.closeSubpath()
                    let fade = 1 - Double(arc.depth) * 0.14
                    context.fill(path, with: .color(model.color(for: arc.item, branch: arc.branch).opacity(fade)))
                    let selected = model.selection.contains(arc.item.id)
                    context.stroke(path, with: .color(selected ? .primary : Color(nsColor: .windowBackgroundColor)),
                                   lineWidth: selected ? 3 : hovered == arc.item.id ? 2.5 : 1)
                }
                let focus = arcs.first { $0.item.id == hovered }?.item
                context.draw(Text(focus?.name ?? model.current?.name.split(separator: "/").last.map(String.init) ?? "/")
                    .font(.headline), at: CGPoint(x: center.x, y: center.y - 10))
                context.draw(Text(ByteFormat.string(focus?.size ?? model.current?.size ?? 0))
                    .font(.title3).monospacedDigit(), at: CGPoint(x: center.x, y: center.y + 12))
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    hovered = hit(point, arcs: arcs, size: geometry.size)?.item.id
                }
            }
            .onTapGesture(count: 2) { if let hovered { model.activate(hovered) } }
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                if let arc = hit(value.location, arcs: arcs, size: geometry.size) {
                    model.selection = [arc.item.id]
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
        }
        .accessibilityLabel("サンバースト図。詳しい操作はリスト表示を使ってください")
    }
}

struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @Binding var preview: URL?

    var body: some View {
        if let path = model.selection.first, let item = model.item(at: path) {
            let verdict = model.verdict(item.path)
            Form {
                SwiftUI.Section {
                    Text(item.name).font(.headline).textSelection(.enabled)
                    Text(Paths.display(item.path)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                SwiftUI.Section("大きさ") {
                    LabeledContent("サイズ", value: ByteFormat.string(item.size))
                    LabeledContent("増加速度", value: rateText(model.report.perDay(item.path)))
                    LabeledContent("更新日", value: dateText(item.modified))
                }
                SwiftUI.Section("安全度") {
                    SafetyBadge(level: verdict.level)
                    Text(verdict.reason).font(.callout)
                }
                if let owner = AppCatalog.ownerID(of: item.path) {
                    SwiftUI.Section("持ち主(推定)") { Text(owner).textSelection(.enabled) }
                }
                SwiftUI.Section {
                    Button("回収かごに入れる") { model.add(paths: model.selection.sorted()) }
                        .disabled(item.kind == .rest || verdict.level == .protected)
                    Button("Finder で表示") { model.showInFinder([item.path]) }
                    Button("Quick Look") { preview = URL(fileURLWithPath: item.path) }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("項目を選んでください", systemImage: "cursorarrow.click")
        }
    }
}
