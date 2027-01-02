import DiskmngCore
import SwiftUI

/// 階層を開閉できる表。開いた分だけ読み込む
struct FileListView: View {
    struct Row: Identifiable {
        var item: Item
        var depth: Int
        var share: Double
        var rate: Double
        var id: String { item.id }
        var name: String { item.name }
        var size: Int64 { item.size }
        var modified: Int64 { item.modified }
    }

    /// 1つのフォルダで表に出す行の上限。超えた分は大きい順の残りをまとめる
    private static let limit = 1000

    @Environment(AppModel.self) private var model
    @State private var order = Order.size

    enum Order: String, CaseIterable { case size = "大きい順", rate = "増加順", modified = "新しい順", name = "名前順" }

    private func sort(_ rows: [Row]) -> [Row] {
        switch order {
        case .size: rows.sorted { $0.size > $1.size }
        case .rate: rows.sorted { $0.rate > $1.rate }
        case .modified: rows.sorted { $0.modified > $1.modified }
        case .name: rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private var rows: [Row] {
        var result: [Row] = []
        func add(_ items: [Item], depth: Int, total: Int64) {
            var shown = Array(items.prefix(Self.limit))
            if items.count > Self.limit, let first = items.first {
                let rest = items.dropFirst(Self.limit)
                let folder = (first.path as NSString).deletingLastPathComponent
                shown.append(Item(id: folder + "/\u{0}more", path: folder, name: "ほか \(rest.count.formatted())項目",
                                  size: rest.reduce(0) { $0 + $1.size }, modified: 0, kind: .rest))
            }
            let level = sort(shown.map { item in
                Row(item: item, depth: depth, share: total > 0 ? Double(item.size) / Double(total) : 0,
                    rate: model.report.perDay(item.path) ?? 0)
            })
            for row in level {
                result.append(row)
                if let node = row.item.node, model.expanded.contains(row.id) {
                    add(model.contents(of: node), depth: depth + 1, total: node.size)
                }
            }
        }
        add(model.items, depth: 0, total: model.current?.size ?? 0)
        return result
    }

    /// 開閉を切り替える。→ で開き、← で閉じる
    private func fold(_ row: Row, _ open: Bool) -> Bool {
        guard row.item.node != nil, model.expanded.contains(row.id) != open else { return false }
        if open { model.expanded.insert(row.id) } else { model.expanded.remove(row.id) }
        return true
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack {
                Spacer()
                PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            CardList(items: rows, selection: $model.selection, style: .select, spacing: 1, section: .disk,
                     open: { model.activate($0.id) }, fold: fold,
                     paths: { $0.item.kind == .rest ? [] : [$0.item.path] }, row: line)
        }
    }

    private func line(_ row: Row) -> some View {
        let folder = row.item.kind == .folder
        // 判定はディスクを読むので、見えている行だけで行う
        let safety = row.item.kind == .rest ? Safety.unknown : model.verdict(row.item.path).level
        let color = model.fill(for: row.item, depth: 0).mark
        return HStack(spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { _ = fold(row, !model.expanded.contains(row.id)) }
            } label: {
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(model.expanded.contains(row.id) ? 90 : 0))
                    .frame(width: 16, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(row.item.node == nil ? 0 : 1)
            .disabled(row.item.node == nil)
            .accessibilityLabel(model.expanded.contains(row.id) ? "閉じる" : "開く")
            IconTile(symbol: folder ? "folder" : FileKind(name: row.name).symbol, color: color, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1).truncationMode(.middle)
                Text(ageText(row.modified)).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if row.rate > 1_000_000 {
                Text(rateText(row.rate)).font(.caption).foregroundStyle(.orange).monospacedDigit().fixedSize()
            }
            if safety != .unknown { SafetyBadge(level: safety) }
            SizeBar(share: row.share, color: color).frame(width: 70)
                .help(row.share.formatted(.percent.precision(.fractionLength(1))))
            Text(ByteFormat.string(row.size)).fontWeight(.medium).monospacedDigit().frame(width: 76, alignment: .trailing)
        }
        .padding(.leading, CGFloat(row.depth) * 18)
    }
}
