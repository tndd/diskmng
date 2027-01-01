/// 図を動かすのは、見て分かる変化があった時だけにする。そのための比較と、前回見せた値
public enum Motion {
    /// `whole` に対して `share` 以上変わった項目があるか
    public static func moved(_ old: [Int64], _ new: [Int64], whole: Int64, share: Double = 0.005) -> Bool {
        guard old.count == new.count else { return true }
        let least = max(1, Double(whole) * share)
        return zip(old, new).contains { Double(abs($0 - $1)) >= least }
    }

    /// アプリ1つの大きさが、並びや表示を直すほど変わったか。小さな揺れは 10MB まで見逃す
    public static func sizeMoved(_ old: Int64, _ new: Int64) -> Bool {
        abs(new - old) >= 10_000_000 && moved([old], [new], whole: max(old, new), share: 0.02)
    }
}

/// 概要の輪に出した内訳
public struct CapacityLook: Codable, Equatable, Sendable {
    public var total: Int64
    public var free: Int64
    public var easy: Int64
    public var caution: Int64

    public init(total: Int64, free: Int64, easy: Int64, caution: Int64) {
        self.total = total
        self.free = free
        self.easy = easy
        self.caution = caution
    }

    /// 消せるもの以外の使用量
    public var other: Int64 { max(0, total - free - easy - caution) }

    public func moved(from old: CapacityLook) -> Bool {
        Motion.moved([old.total, old.other, old.easy, old.caution, old.free],
                     [total, other, easy, caution, free], whole: total)
    }
}
