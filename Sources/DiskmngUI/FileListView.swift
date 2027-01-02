import AppKit
import DiskmngCore
import SwiftUI

/// 複数列のリスト。フォルダを選ぶと右に次の列が増え、行の高さと棒で大きさを示す
struct FileListView: View {
    struct Row: Identifiable {
        var item: Item
        /// 列の中で一番大きいものを 1 とした割合
        var share: Double
        var height: CGFloat
        var color: Color
        var id: String { item.id }
    }

    fileprivate struct Column: Identifiable {
        var folder: DirNode
        var id: String
        var rows: [Row]
        /// この列で開いているフォルダ
        var opened: String?

        /// 行の上端と高さ(スクロールする前の位置)
        func frame(of id: String) -> (top: CGFloat, height: CGFloat)? {
            var top = FileListView.inset
            for row in rows {
                if row.id == id { return (top, row.height) }
                top += row.height + FileListView.spacing
            }
            return nil
        }

        var contentHeight: CGFloat {
            rows.reduce(FileListView.inset) { $0 + $1.height + FileListView.spacing }
        }
    }

    /// 1つの列に出す行の上限。超えた分は大きい順の残りをまとめる
    private static let limit = 1000
    private static let width: CGFloat = 220
    fileprivate static let linkWidth: CGFloat = 24
    nonisolated fileprivate static let spacing: CGFloat = 2
    nonisolated fileprivate static let inset: CGFloat = 4

    @Environment(AppModel.self) private var model
    @State private var order = Order.size
    /// 列ごとの縦のスクロール位置。読むのは帯だけにする
    @State private var offsets = Offsets()
    /// ⇧ と矢印キーの起点
    @State private var cursor: String?
    @State private var position = ScrollPosition(edge: .leading)
    @FocusState private var focused: Bool

    /// ここの画面全体で持つと、スクロールのたびに全部の列を作り直して引っかかる
    @Observable fileprivate final class Offsets {
        var byColumn: [String: CGFloat] = [:]
    }

    enum Order: String, CaseIterable { case size = "大きい順", rate = "増加順", modified = "新しい順", name = "名前順" }

    private func sorted(_ items: [Item]) -> [Item] {
        switch order {
        case .size: items.sorted { $0.size > $1.size }
        case .rate: items.sorted { model.report.perDay($0.path) ?? 0 > model.report.perDay($1.path) ?? 0 }
        case .modified: items.sorted { $0.modified > $1.modified }
        case .name: items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// hue は2列目以降で、一番左の列で開いているフォルダ。中のフォルダはその色を引き継ぐ
    private func rows(_ items: [Item], hue: String?) -> [Row] {
        var shown = Array(items.prefix(Self.limit))
        if items.count > Self.limit, let first = items.first {
            let rest = items.dropFirst(Self.limit)
            let folder = (first.path as NSString).deletingLastPathComponent
            shown.append(Item(id: folder + "/\u{0}more", path: folder, name: "ほか \(rest.count.formatted())項目",
                              size: rest.reduce(0) { $0 + $1.size }, modified: 0, kind: .rest))
        }
        shown = sorted(shown)
        let sizes = shown.map(\.size)
        let shares = ColumnMetrics.shares(sizes)
        // 場所で色分けする時は、同じ色のフォルダを大きさの順に薄くして見分ける。
        // 安全度と増加は色そのものに意味があるので、濃さを変えない
        let shaded = model.colorMode == .branch
        let keys = shown.map { shaded && $0.kind == .folder ? model.colors.index(hue ?? $0.path) : -1 }
        let ranks = ColumnMetrics.ranks(colors: keys, sizes: sizes)
        return shown.indices.map { index in
            let item = shown[index]
            var color = model.fill(for: item, depth: 0).mark
            if keys[index] >= 0 {
                if let hue { color = Palette.branch(model.colors.index(hue), theme: model.theme, depth: 0).mark }
                color = color.opacity(ColumnMetrics.shade(rank: ranks[index]))
            }
            return Row(item: item, share: shares[index],
                       height: ColumnMetrics.height(share: shares[index]), color: color)
        }
    }

    private var columns: [Column] {
        guard let current = model.current else { return [] }
        var result: [Column] = []
        var folders = [current]
        for path in model.columns {
            guard let node = model.tree?.node(at: path) else { break }
            folders.append(node)
        }
        for (index, folder) in folders.enumerated() {
            let items = index == 0 ? model.items : model.contents(of: folder)
            let hue = index == 0 ? nil : folders[1].path
            result.append(Column(folder: folder, id: folder.path, rows: rows(items, hue: hue),
                                 opened: index + 1 < folders.count ? folders[index + 1].path : nil))
        }
        return result
    }

    var body: some View {
        let columns = columns
        VStack(spacing: 0) {
            HStack {
                Spacer()
                PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            GeometryReader { geometry in
                ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                                view(column, index: index, columns: columns)
                                    .frame(width: Self.width)
                                    .transition(.opacity.combined(with: .offset(x: -12)))
                                if index + 1 < columns.count {
                                    LinkView(column: column, next: columns[index + 1], height: geometry.size.height,
                                             offsets: offsets)
                                        .background { separator }
                                } else {
                                    // 一番右の列にも、他の列と同じ位置に線を引く
                                    Color.clear.frame(width: Self.linkWidth).background { separator }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                .probed("columns")
                .thinScroller(.horizontal)
                .scrollPosition($position)
                // 列が増える間は右端を保ち、伸びきってからもう一度合わせる
                .defaultScrollAnchor(.trailing, for: .sizeChanges)
                .task(id: columns.map(\.id)) {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    withAnimation(soft()) { position.scrollTo(edge: .trailing) }
                }
            }
            BarSpace(section: .disk)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.leftArrow) { leave() }
        .onKeyPress(.rightArrow) { enter() }
        .onKeyPress(.return) {
            guard let path = cursor ?? model.selection.first, let node = model.tree?.node(at: path)
            else { return .ignored }
            model.open(node)
            return .handled
        }
    }

    /// 列を区切る薄い線。帯の下に敷く
    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(width: 1)
    }

    private func view(_ column: Column, index: Int, columns: [Column]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Self.spacing) {
                    ForEach(column.rows) { row in
                        line(row, column: column, linked: row.id == column.opened)
                            .probed("row:" + row.id)
                            .id(row.id)
                            .onTapGesture { click(row, at: index, in: columns) }
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                if let node = row.item.node { model.open(node) }
                            })
                            .contextMenu { ItemMenu(paths: targets(row, columns)) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(model.selection.contains(row.id)
                                                    ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { click(row, at: index, in: columns) }
                    }
                }
                .padding(.vertical, Self.inset)
            }
            .probed("column:" + column.id)
            .thinScroller(.vertical)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                action: { _, offset in offsets.byColumn[column.id] = offset }
            .onDisappear { offsets.byColumn[column.id] = nil }
            .onAppear { if let opened = column.opened { proxy.scrollTo(opened) } }
            .onChange(of: cursor) { _, id in
                if let id, column.rows.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
            }
        }
    }

    private func line(_ row: Row, column: Column, linked: Bool) -> some View {
        let selected = model.selection.contains(row.id)
        // 判定はディスクを読むので、見えている行だけで行う
        let safety = row.item.kind == .rest ? Safety.unknown : model.verdict(row.item.path).level
        let rate = model.report.perDay(row.item.path) ?? 0
        let radius: CGFloat = 5
        let strip: CGFloat = linked || selected ? 9 : 6
        // 行の地は左の柱の中心まで潜り込ませて、丸みどうしの間に隙間を作らない。
        // 次の列につながる行は、帯と切れ目なく見えるように右の角を丸めない
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                           bottomTrailingRadius: linked ? 0 : radius,
                                           topTrailingRadius: linked ? 0 : radius, style: .continuous)
        return ZStack(alignment: .leading) {
            HStack(spacing: 5) {
                Text(row.item.name).lineLimit(1).truncationMode(.middle)
                    .fontWeight(linked || selected ? .medium : .regular)
                Spacer(minLength: 4)
                if rate > 1_000_000 {
                    Image(systemName: "arrow.up.right").font(.caption2.bold()).foregroundStyle(.orange)
                        .help(rateText(rate)).accessibilityLabel("増加 \(rateText(rate))")
                }
                if safety != .unknown {
                    Image(systemName: safety.symbol).font(.caption2).foregroundStyle(Palette.safety(safety))
                        .help(safety.rawValue).accessibilityLabel(safety.rawValue)
                }
                Text(ByteFormat.string(row.item.size)).font(.caption).monospacedDigit()
                    .foregroundStyle(.secondary).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary).opacity(row.item.node == nil ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .padding(.leading, strip / 2 + 6).padding(.trailing, 6)
            .frame(maxHeight: .infinity)
            // 棒の長さは柱の右端から測る
            .background {
                row.color.opacity(0.18).scaleEffect(x: row.share, anchor: .leading).padding(.leading, strip / 2)
            }
            .background(alignment: .leading) { row.color.opacity(0.18).frame(width: strip / 2) }
            .background {
                if linked { row.color.opacity(0.22) }
                if selected { Rectangle().fill(.tint.opacity(0.18)) }
            }
            .clipShape(shape)
            .overlay {
                if selected { shape.strokeBorder(.tint.opacity(focused ? 0.8 : 0.5), lineWidth: 1.5) }
            }
            .padding(.leading, strip / 2)
            // 柱の色は薄いことがあるので、下に潜った地が透けないようにする
            Capsule().fill(row.color)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .frame(width: strip)
        }
        .frame(height: row.height)
        .contentShape(Rectangle())
    }

    /// 開いている行と、次の列全体をつなぐ帯。行が画面の外にある時は、列の上端か下端に留める
    private struct LinkView: View {
        let column: Column
        let next: Column
        let height: CGFloat
        let offsets: Offsets
        @Environment(\.probe) private var probe

        var body: some View {
            if let opened = column.opened, let frame = column.frame(of: opened),
               let row = column.rows.first(where: { $0.id == opened }) {
                let offset = offsets.byColumn[column.id] ?? 0, nextOffset = offsets.byColumn[next.id] ?? 0
                let top = min(height - 3, max(0, frame.top - offset))
                let bottom = max(top + 3, min(height, frame.top + frame.height - offset))
                let end = max(bottom - top, min(height, next.contentHeight - nextOffset))
                let band = ViewProbe.Band(top: top, bottom: bottom,
                                          start: max(0, FileListView.inset - nextOffset), end: end)
                Link(top: band.top, bottom: band.bottom, start: band.start, end: band.end)
                    .fill(row.color.opacity(0.24))
                    .frame(width: FileListView.linkWidth, height: height)
                    .accessibilityHidden(true)
                    .probed("band:" + column.id)
                    .onChange(of: band, initial: true) { probe?.bands[column.id] = band }
            } else {
                Color.clear.frame(width: FileListView.linkWidth)
            }
        }
    }

    private struct Link: Shape {
        var top, bottom, start, end: CGFloat

        func path(in rect: CGRect) -> Path {
            let middle = rect.width / 2
            var path = Path()
            path.move(to: CGPoint(x: 0, y: top))
            path.addCurve(to: CGPoint(x: rect.width, y: start), control1: CGPoint(x: middle, y: top),
                          control2: CGPoint(x: middle, y: start))
            path.addLine(to: CGPoint(x: rect.width, y: end))
            path.addCurve(to: CGPoint(x: 0, y: bottom), control1: CGPoint(x: middle, y: end),
                          control2: CGPoint(x: middle, y: bottom))
            path.closeSubpath()
            return path
        }
    }

    /// index の列の row までを開いた並び。フォルダでなければ、その列で止める
    private func chain(_ row: Row, at index: Int) -> [String] {
        Array(model.columns.prefix(index)) + (row.item.node == nil ? [] : [row.id])
    }

    private func click(_ row: Row, at index: Int, in columns: [Column]) {
        focused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            cursor = row.id
            return model.toggleSelection(row.id)
        }
        let rows = columns[index].rows
        if flags.contains(.shift), let from = rows.firstIndex(where: { $0.id == cursor }),
           let to = rows.firstIndex(where: { $0.id == row.id }) {
            model.selection.formUnion(rows[min(from, to)...max(from, to)].map(\.id))
            return
        }
        cursor = row.id
        model.selection = [row.id]
        withAnimation(soft()) { model.showColumns(chain(row, at: index)) }
    }

    /// 選んだ行の上なら、選んだもの全部を対象にする
    private func targets(_ row: Row, _ columns: [Column]) -> [String] {
        let all = columns.flatMap(\.rows).filter { $0.item.kind != .rest }
        if model.selection.contains(row.id) { return all.filter { model.selection.contains($0.id) }.map(\.item.path) }
        return row.item.kind == .rest ? [] : [row.item.path]
    }

    /// 矢印キーの今の位置。列の番号と、その中の番号
    private func current(_ columns: [Column]) -> (column: Int, row: Int)? {
        for id in [cursor, model.selection.first].compactMap({ $0 }) where model.selection.contains(id) {
            for (index, column) in columns.enumerated() {
                if let row = column.rows.firstIndex(where: { $0.id == id }) { return (index, row) }
            }
        }
        return nil
    }

    /// record は、別の列へ移る時に指定して「戻る」で戻れるようにする
    private func select(_ row: Row, at index: Int, record: Bool = false) {
        cursor = row.id
        model.selection = [row.id]
        withAnimation(soft()) { model.showColumns(chain(row, at: index), record: record) }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        let columns = columns
        guard let now = current(columns) else {
            guard let first = columns.first?.rows.first else { return .ignored }
            select(first, at: 0)
            return .handled
        }
        let rows = columns[now.column].rows
        select(rows[min(rows.count - 1, max(0, now.row + delta))], at: now.column)
        return .handled
    }

    /// → で、開いているフォルダの列へ移る
    private func enter() -> KeyPress.Result {
        let columns = columns
        guard let now = current(columns), now.column + 1 < columns.count,
              let first = columns[now.column + 1].rows.first else { return .ignored }
        select(first, at: now.column + 1, record: true)
        return .handled
    }

    /// ← で、親の列へ戻る。一番左の列なら上の階層へ
    private func leave() -> KeyPress.Result {
        let columns = columns
        guard let now = current(columns), now.column > 0 else {
            model.goUp()
            cursor = model.selection.first
            return .handled
        }
        let parent = columns[now.column - 1]
        if let row = parent.rows.first(where: { $0.id == parent.opened }) { select(row, at: now.column - 1, record: true) }
        return .handled
    }
}
