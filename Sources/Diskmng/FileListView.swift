import DiskmngCore
import SwiftUI

/// 階層を開閉できる表。開いた分だけ読み込む
struct FileListView: View {
    struct Row: Identifiable {
        var item: Item
        var depth: Int
        var share: Double
        var rate: Double
        var safety: Safety
        var id: String { item.id }
        var name: String { item.name }
        var size: Int64 { item.size }
        var modified: Int64 { item.modified }
        var safetyName: String { safety.rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var order = [KeyPathComparator(\Row.size, order: .reverse)]
    @SceneStorage("listColumns") private var columns: TableColumnCustomization<Row>

    private var rows: [Row] {
        var result: [Row] = []
        func add(_ items: [Item], depth: Int, total: Int64) {
            let level = items.map { item in
                Row(item: item, depth: depth, share: total > 0 ? Double(item.size) / Double(total) : 0,
                    rate: model.report.perDay(item.path) ?? 0,
                    safety: model.verdict(item.path).level)
            }.sorted(using: order)
            for row in level {
                result.append(row)
                if let node = row.item.node, model.expanded.contains(row.id) {
                    add(Items.children(of: node, listFiles: true), depth: depth + 1, total: node.size)
                }
            }
        }
        add(model.items, depth: 0, total: model.current?.size ?? 0)
        return result
    }

    var body: some View {
        @Bindable var model = model
        Table(rows, selection: $model.selection, sortOrder: $order, columnCustomization: $columns) {
            TableColumn("名前", value: \.name) { row in
                HStack(spacing: 4) {
                    Button {
                        if model.expanded.remove(row.id) == nil { model.expanded.insert(row.id) }
                    } label: {
                        Image(systemName: model.expanded.contains(row.id) ? "chevron.down" : "chevron.right")
                            .frame(width: 12)
                    }
                    .buttonStyle(.plain)
                    .opacity(row.item.node == nil ? 0 : 1)
                    .disabled(row.item.node == nil)
                    Image(systemName: row.item.kind == .folder ? "folder.fill" : "doc")
                        .foregroundStyle(row.item.kind == .folder ? Color.accentColor : .secondary)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, CGFloat(row.depth) * 16)
            }
            .width(min: 200, ideal: 320)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("サイズ", value: \.size) { Text(ByteFormat.string($0.size)).monospacedDigit() }
                .width(80).customizationID("size")
            TableColumn("割合", value: \.share) { row in
                ProgressView(value: min(1, row.share)).help(row.share.formatted(.percent.precision(.fractionLength(1))))
            }
            .width(80).customizationID("share")
            TableColumn("増加速度", value: \.rate) { row in
                Text(rateText(model.report.perDay(row.item.path))).monospacedDigit()
            }
            .width(100).customizationID("rate")
            TableColumn("安全度", value: \.safetyName) { SafetyBadge(level: $0.safety) }
                .width(100).customizationID("safety")
            TableColumn("更新日", value: \.modified) { Text(dateText($0.modified)) }
                .width(90).customizationID("modified")
        }
        .contextMenu(forSelectionType: String.self) { ids in
            ItemMenu(paths: ids.sorted())
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { model.activate(id) }
        }
    }
}
