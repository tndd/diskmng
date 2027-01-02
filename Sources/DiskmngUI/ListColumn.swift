import DiskmngCore
import SwiftUI

/// リストの1行
struct ListRow: Identifiable, Sendable {
    var item: Item
    /// 列の中で一番大きいものを 1 とした割合
    var share: Double
    var height: CGFloat
    var color: Color
    /// 1日あたりの増加。まとめた行では 0
    var rate: Double
    var id: String { item.id }
}

enum ListOrder: String, CaseIterable, Identifiable {
    case size = "大きい順", rate = "増加順", modified = "新しい順", name = "名前順"
    var id: String { rawValue }

    func sorted(_ rows: [ListRow]) -> [ListRow] {
        switch self {
        case .size: rows.sorted { $0.item.size > $1.item.size }
        case .rate: rows.sorted { $0.rate > $1.rate }
        case .modified: rows.sorted { $0.item.modified > $1.item.modified }
        case .name: rows.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
        }
    }
}

extension AppModel {
    /// フォルダ1つ分の行。hue は2列目以降で、一番左の列で開いているフォルダ。中のフォルダはその色を引き継ぐ
    func listRows(of folder: DirNode, path: String, hue: String?) -> [ListRow] {
        let items = Items.limited(contents(of: folder), in: path, to: FileListView.limit)
        let sizes = items.map(\.size)
        let shares = ColumnMetrics.shares(sizes)
        // 場所で色分けする時は、同じ色のフォルダを大きさの順に薄くして見分ける。
        // 安全度と増加は色そのものに意味があるので、濃さを変えない
        let shaded = colorMode == .branch
        let inherited = hue.map { colors.index($0) }
        let keys = items.map { shaded && $0.kind == .folder ? inherited ?? colors.index($0.path) : -1 }
        let ranks = ColumnMetrics.ranks(colors: keys, sizes: sizes)
        return listOrder.sorted(items.indices.map { index in
            let item = items[index]
            let color = keys[index] >= 0
                ? Palette.branch(keys[index], theme: theme, depth: 0).mark
                    .opacity(ColumnMetrics.shade(rank: ranks[index]))
                : fill(for: item, depth: 0).mark
            // まとめた行のパスは親のフォルダなので、その増加を行のものとして出さない
            return ListRow(item: item, share: shares[index], height: ColumnMetrics.height(share: shares[index]),
                           color: color, rate: item.kind == .rest ? 0 : report.perDay(item.path) ?? 0)
        })
    }
}

/// 1つの列に出す中身。作った後は変えないので、同じものなら画面を作り直さなくてよい
final class ListColumn: Identifiable, Sendable {
    nonisolated static let spacing: CGFloat = 2
    nonisolated static let inset: CGFloat = 4

    /// フォルダのパス
    let id: String
    let rows: [ListRow]
    let contentHeight: CGFloat
    private let indices: [String: Int]
    /// 行の上端(スクロールする前の位置)
    private let tops: [CGFloat]

    init(id: String, rows: [ListRow]) {
        self.id = id
        self.rows = rows
        var top = Self.inset, tops: [CGFloat] = []
        for row in rows {
            tops.append(top)
            top += row.height + Self.spacing
        }
        self.tops = tops
        contentHeight = top
        indices = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func index(of id: String) -> Int? { indices[id] }

    func frame(of id: String) -> (top: CGFloat, height: CGFloat)? {
        indices[id].map { (tops[$0], rows[$0].height) }
    }
}

/// 作った列を、中身や並べ方が変わるまで使い回す
@MainActor final class ListColumnCache {
    struct Key: Equatable {
        /// 引き継ぐ色のフォルダ。一番左の列では nil
        var hue: String?
        var order: ListOrder
        var colorMode: ColorMode
        var theme: Theme
        var version: Int
    }

    private var kept: [String: (key: Key, column: ListColumn)] = [:]

    func column(_ folder: String, key: Key, make: () -> [ListRow]) -> ListColumn {
        if let found = kept[folder], found.key == key { return found.column }
        let column = ListColumn(id: folder, rows: make())
        // 矢印キーで通り過ぎたフォルダを溜め込まない
        if kept.count >= 32 { kept = [:] }
        kept[folder] = (key, column)
        return column
    }
}
