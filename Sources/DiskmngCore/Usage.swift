import Foundation

/// 時刻を、この Mac の時間帯での日の番号にする
public struct DayIndex: Sendable {
    private let offset: TimeInterval

    public init(timeZone: TimeZone = .current) { offset = TimeInterval(timeZone.secondsFromGMT()) }

    public func index(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 + offset) / 86_400).rounded(.down)) }
    /// その日の始まり
    public func date(_ index: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(index) * 86_400 - offset) }
}

/// 1日ごとの使用量
public struct UsageDay: Sendable, Identifiable, Equatable {
    public var id: Int
    public var date: Date
    public var used: Int64
    /// 測った値ではなく、ファイルの作成日からの推定
    public var estimated: Bool

    /// 推定で遡る長さ(秒)
    static let estimateWindow: Int64 = 31 * 86_400

    /// 測った日はその日の最後の値にまとめる。最初に測った日より前は、後から作られた分を引いて推定する。
    /// 消されたファイルは分からないので、推定は実際より小さくなり得る
    public static func series(samples: [(time: Date, used: Int64)], created: [Int: Int64],
                              days: DayIndex = DayIndex()) -> [UsageDay] {
        var measured: [Int: Int64] = [:]
        for sample in samples.sorted(by: { $0.time < $1.time }) { measured[days.index(sample.time)] = sample.used }
        guard let first = measured.keys.min(), var used = measured[first] else { return [] }
        var result = measured.sorted { $0.key < $1.key }.map {
            UsageDay(id: $0.key, date: days.date($0.key), used: $0.value, estimated: false)
        }
        guard let oldest = created.keys.filter({ $0 <= first }).min() else { return result }
        // 一番古い日の途中からしか分からないので、その日までにする
        for day in stride(from: first - 1, through: oldest, by: -1) {
            used = max(0, used - (created[day + 1] ?? 0))
            result.insert(UsageDay(id: day, date: days.date(day), used: used, estimated: true), at: 0)
        }
        return result
    }
}

extension DirNode {
    /// 作成日ごとの合計
    public func createdByDay() -> [Int: Int64] {
        var result: [Int: Int64] = [:]
        walk { node in
            for item in node.created { result[item.day, default: 0] += item.bytes }
            return true
        }
        return result
    }
}
