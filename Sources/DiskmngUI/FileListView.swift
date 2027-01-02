import AppKit
import DiskmngCore
import SwiftUI

/// 複数列のリスト。フォルダを選ぶと右に次の列が増え、行の高さと棒で大きさを示す
struct FileListView: View {
    /// 1つの列に出す行の上限。超えた分は大きい順の残りをまとめる
    static let limit = 1000
    fileprivate static let linkWidth: CGFloat = 24
    private static let margin: CGFloat = 16

    /// 列がちょうど収まる幅。一番右まで送った時に、左の列が途中で切れない
    private static func width(in available: CGFloat) -> CGFloat {
        let space = max(0, available - margin * 2)
        let count = max(1, (space / (190 + linkWidth)).rounded(.down))
        return max(190, (space / count - linkWidth).rounded(.down))
    }

    /// 横送りを列の境目で止める
    private struct ColumnSnap: ScrollTargetBehavior {
        let step: CGFloat

        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            let end = max(0, context.contentSize.width - context.containerSize.width)
            // 端まで送ろうとした時は、端数を残さない
            let x = target.rect.minX >= end - 1 ? end : (target.rect.minX / step).rounded() * step
            target.rect.origin.x = min(end, max(0, x))
        }
    }

    @Environment(AppModel.self) private var model
    /// 列ごとの縦のスクロール位置。読むのは帯だけにする
    @State private var offsets = Offsets()
    @State private var cache = ListColumnCache()
    @State private var position = ScrollPosition(edge: .leading)
    @FocusState private var focused: Bool
    @Environment(\.probe) private var probe

    /// ここの画面全体で持つと、スクロールのたびに全部の列を作り直して引っかかる
    @Observable fileprivate final class Offsets {
        var byColumn: [String: CGFloat] = [:]
    }

    private var columns: [ListColumn] {
        guard let current = model.current else { return [] }
        var folders = [current]
        for path in model.columns {
            guard let node = model.tree?.node(at: path) else { break }
            folders.append(node)
        }
        return folders.enumerated().map { index, folder in
            let path = folder.path, hue = index == 0 ? nil : folders[1].path
            let key = ListColumnCache.Key(hue: hue, order: model.listOrder, colorMode: model.colorMode, theme: model.theme,
                                          version: model.contentVersion)
            return cache.column(path, key: key) {
                probe?.built.append(path)
                return model.listRows(of: folder, path: path, hue: hue)
            }
        }
    }

    var body: some View {
        let columns = columns
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let width = Self.width(in: geometry.size.width)
                ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                                ColumnView(column: column, focused: focused, offsets: offsets, click: click,
                                           targets: targets)
                                    .equatable()
                                    .frame(width: width)
                                    .transition(.opacity.combined(with: .offset(x: -12)))
                                if index + 1 < columns.count {
                                    LinkView(column: column, next: columns[index + 1], opened: columns[index + 1].id,
                                             height: geometry.size.height, offsets: offsets)
                                        .background { separator }
                                } else {
                                    // 一番右の列にも、他の列と同じ位置に線を引く
                                    Color.clear.frame(width: Self.linkWidth).background { separator }
                                }
                            }
                        }
                        .padding(.horizontal, Self.margin)
                    }
                .probed("columns")
                .thinScroller(.horizontal, position: $position)
                .scrollTargetBehavior(ColumnSnap(step: width + Self.linkWidth))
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
            let columns = columns
            guard let now = current(columns), let node = columns[now.column].rows[now.row].item.node
            else { return .ignored }
            model.open(node)
            return .handled
        }
    }

    /// 列を区切る薄い線。帯の下に敷く
    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(width: 1)
    }

    /// 1つの列。選択はここでは読まず、見えている行だけが読む。選ぶたびに全部の行を比べ直さないため
    private struct ColumnView: View, Equatable {
        let column: ListColumn
        let focused: Bool
        let offsets: Offsets
        let click: (ListRow, String) -> Void
        let targets: (ListRow) -> [String]
        @Environment(AppModel.self) private var model

        nonisolated static func == (a: Self, b: Self) -> Bool { a.column === b.column && a.focused == b.focused }

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: ListColumn.spacing) {
                        ForEach(column.rows) { row in
                            RowView(row: row, focused: focused, click: { click(row, column.id) },
                                    targets: { targets(row) })
                                .probed("row:" + row.id)
                        }
                    }
                    .padding(.vertical, ListColumn.inset)
                }
                .probed("column:" + column.id)
                .thinScroller(.vertical)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                    action: { _, offset in offsets.byColumn[column.id] = offset }
                .onDisappear { offsets.byColumn[column.id] = nil }
                .onAppear {
                    // 開いているフォルダか、検索などで選んだものを見える所に出す
                    if let id = (model.columns + model.selection).first(where: { column.index(of: $0) != nil }) {
                        proxy.scrollTo(id)
                    }
                }
                .background { Follower(column: column, proxy: proxy) }
            }
        }
    }

    /// 1つだけを選び直した時に、その行まで送る
    private struct Follower: View {
        let column: ListColumn
        let proxy: ScrollViewProxy
        @Environment(AppModel.self) private var model

        var body: some View {
            Color.clear.onChange(of: model.selection) { old, new in
                if new.count == 1, let id = new.first, !old.contains(id), column.index(of: id) != nil {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private struct RowView: View {
        let row: ListRow
        let focused: Bool
        let click: () -> Void
        let targets: () -> [String]
        @Environment(AppModel.self) private var model

        var body: some View {
            let selected = model.selection.contains(row.id)
            line(selected: selected, linked: model.columns.contains(row.id))
                .onTapGesture(perform: click)
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    if let node = row.item.node { model.open(node) }
                })
                .contextMenu { RowMenu(targets: targets) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, click)
        }

        private func line(selected: Bool, linked: Bool) -> some View {
            // 判定はディスクを読むので、見えている行だけで行う
            let safety = row.item.kind == .rest ? Safety.unknown : model.verdict(row.item.path).level
            let rate = row.rate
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
    }

    /// 対象は、メニューを開く時に集める
    private struct RowMenu: View {
        let targets: () -> [String]
        var body: some View { ItemMenu(paths: targets()) }
    }

    /// 開いている行と、次の列全体をつなぐ帯。行が画面の外にある時は、列の上端か下端に留める
    private struct LinkView: View {
        let column: ListColumn
        let next: ListColumn
        let opened: String
        let height: CGFloat
        let offsets: Offsets
        @Environment(\.probe) private var probe

        var body: some View {
            if let index = column.index(of: opened), let frame = column.frame(of: opened) {
                let row = column.rows[index]
                let offset = offsets.byColumn[column.id] ?? 0, nextOffset = offsets.byColumn[next.id] ?? 0
                let top = min(height - 3, max(0, frame.top - offset))
                let bottom = max(top + 3, min(height, frame.top + frame.height - offset))
                let end = max(bottom - top, min(height, next.contentHeight - nextOffset))
                let band = ViewProbe.Band(top: top, bottom: bottom,
                                          start: max(0, ListColumn.inset - nextOffset), end: end)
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
    private func chain(_ row: ListRow, at index: Int) -> [String] {
        Array(model.columns.prefix(index)) + (row.item.node == nil ? [] : [row.id])
    }

    private func click(_ row: ListRow, in folder: String) {
        focused = true
        let columns = columns
        // ⇧ クリックは、同じ列の中なら間をまとめて選ぶ
        if NSEvent.modifierFlags.contains(.shift), let index = columns.firstIndex(where: { $0.id == folder }),
           let from = current(columns), from.column == index, let to = columns[index].index(of: row.id) {
            model.selection.formUnion(columns[index].rows[min(from.row, to)...max(from.row, to)].map(\.id))
            return
        }
        guard model.click(row.id, in: folder), let index = columns.firstIndex(where: { $0.id == folder })
        else { return }
        withAnimation(soft()) { model.showColumns(chain(row, at: index)) }
    }

    /// 選んだ行の上なら、選んだもの全部を対象にする
    private func targets(_ row: ListRow) -> [String] {
        guard model.selection.contains(row.id) else { return row.item.kind == .rest ? [] : [row.item.path] }
        let columns = columns
        return model.selection.sorted().compactMap { id in
            columns.lazy.compactMap { column in column.index(of: id).map { column.rows[$0].item } }.first
        }.filter { $0.kind != .rest }.map(\.path)
    }

    /// 矢印キーの今の位置。列の番号と、その中の番号
    private func current(_ columns: [ListColumn]) -> (column: Int, row: Int)? {
        guard let id = model.selected else { return nil }
        for (index, column) in columns.enumerated() {
            if let row = column.index(of: id) { return (index, row) }
        }
        return nil
    }

    /// record は、「戻る」で戻れるようにする時に指定する。矢印キーで同じ列の中を移るだけなら残さない
    private func select(_ row: ListRow, at index: Int, record: Bool = false) {
        model.pick(row.id)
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
            return .handled
        }
        let parent = columns[now.column - 1]
        if let row = parent.index(of: columns[now.column].id) { select(parent.rows[row], at: now.column - 1, record: true) }
        return .handled
    }
}
