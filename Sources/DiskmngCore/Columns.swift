import Foundation

/// 「ディスク」の画面で見ている場所。folder は一番左の列、columns はそこから順に開いたフォルダ
public struct Place: Equatable, Sendable {
    public var folder: String
    public var columns: [String]

    public init(folder: String, columns: [String] = []) {
        self.folder = folder
        self.columns = columns
    }

    /// 列のうち、folder から親子の順につながっている分。ダブルクリックでは、そのフォルダを左端の列にした後で
    /// 1回クリックの処理も走り、同じフォルダがもう一度足されるので、それを除く
    public static func linked(_ columns: [String], from folder: String) -> [String] {
        var parent = folder
        return Array(columns.prefix { path in
            defer { parent = path }
            return path != parent && (path as NSString).deletingLastPathComponent == parent
        })
    }
}

/// 「戻る」のための、前に見ていた場所の並び
public struct PlaceHistory: Sendable {
    private static let limit = 100
    public private(set) var past: [Place] = []

    public init() {}

    /// place から next へ移る前に呼ぶ。同じ場所なら何もしない
    public mutating func leave(_ place: Place, for next: Place) {
        guard place != next, past.last != place else { return }
        past.append(place)
        if past.count > Self.limit { past.removeFirst() }
    }

    /// なくなったフォルダを除く。「戻る」を押せるのに、何も起きないことがないようにする
    public mutating func prune(exists: (String) -> Bool) {
        past = past.compactMap { place in
            guard exists(place.folder) else { return nil }
            return Place(folder: place.folder, columns: Array(place.columns.prefix(while: exists)))
        }
    }

    /// 戻れる場所があるか。列を見せない図では、列だけが違う場所は数えない
    public func canGoBack(from current: Place, ignoringColumns: Bool) -> Bool {
        past.contains { ignoringColumns ? $0.folder != current.folder : $0 != current }
    }

    /// 直前の場所を取り出す。なくなったフォルダは飛ばし、途中の列がなくなっていればそこまでにする。
    /// 今の場所と同じになるものも飛ばす
    public mutating func back(from current: Place, ignoringColumns: Bool = false,
                              exists: (String) -> Bool) -> Place? {
        while var place = past.popLast() {
            guard exists(place.folder) else { continue }
            place.columns = Array(place.columns.prefix(while: exists))
            if ignoringColumns ? place.folder != current.folder : place != current { return place }
        }
        return nil
    }
}

public enum ColumnMetrics {
    public static let minHeight = 28.0
    public static let maxHeight = 84.0

    /// 列の中で一番大きいものを 1 とした割合
    public static func shares(_ sizes: [Int64]) -> [Double] {
        let largest = sizes.max() ?? 0
        return sizes.map { largest > 0 ? Double(max(0, $0)) / Double(largest) : 0 }
    }

    /// 行の高さ。小さいものも読めて押せて、大きいものが列を占領しないように下限と上限を置く
    public static func height(share: Double) -> Double {
        (minHeight + (maxHeight - minHeight) * min(1, max(0, share))).rounded()
    }

    /// 同じ色のものの中で、大きい方から何番目か(0 から)。並べ替えても変わらない
    public static func ranks(colors: [Int], sizes: [Int64]) -> [Int] {
        var result = [Int](repeating: 0, count: colors.count)
        var used: [Int: Int] = [:]
        for index in colors.indices.sorted(by: { sizes[$0] > sizes[$1] }) {
            result[index] = used[colors[index], default: 0]
            used[colors[index], default: 0] += 1
        }
        return result
    }

    /// 柱の濃さ。後ろの順位ほど薄くするが、見えなくはしない
    public static func shade(rank: Int) -> Double { max(0.4, 1 - Double(rank) * 0.15) }
}
