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
        var order: FileListView.Order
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
