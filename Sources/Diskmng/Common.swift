import DiskmngCore
import SwiftUI

enum Palette {
    /// Finder のタグ色を、鮮やかさを保ったまま暗くした色。ライトでもダークでも同じにする
    private static let blue = 0x0A7AE6, green = 0x1FA33C, orange = 0xD97F00
    private static let purple = 0xA64FD0, red = 0xDE473F, yellow = 0xB89B00, gray = 0x7C7C80
    private static let spaceGray = 0x4E5058
    /// 色は大きいフォルダから順に割り当てるので、先頭が一番大きいフォルダの色になる
    private static let branches = [spaceGray, blue, green, orange, purple, red, yellow]
    /// 図の上の文字。塗りが常に濃いので、外観によらず白にする
    static let ink = Color.white

    /// 深い階層ほど白を少し混ぜて、親と区別する
    private static func tint(_ hex: Int, depth: Int) -> Color {
        let white = [0, 0.16, 0.28][min(depth, 2)]
        func channel(_ shift: Int) -> Double {
            let value = Double(hex >> shift & 0xFF) / 255
            return value + (1 - value) * white
        }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }

    static var branchCount: Int { branches.count }
    static func branch(_ index: Int, depth: Int) -> Color { tint(branches[index % branches.count], depth: depth) }
    static func rest(depth: Int) -> Color { tint(gray, depth: depth) }

    static func safety(_ level: Safety) -> Color {
        switch level {
        case .regenerable: .green
        case .caution: .orange
        case .protected: .red
        case .unknown: .gray
        }
    }

    /// 図を安全度で塗る色
    static func safetyFill(_ level: Safety, depth: Int) -> Color {
        let hex = switch level {
        case .regenerable: green
        case .caution: orange
        case .protected: red
        case .unknown: gray
        }
        return tint(hex, depth: depth)
    }

    /// 1日あたりの増加量(バイト)で塗る色。1MB/日 を黄、1GB/日 以上を赤にする
    static func growthFill(_ perDay: Double?, depth: Int) -> Color {
        guard let perDay, perDay > 1_000_000 else { return rest(depth: depth) }
        let level = min(1, (log10(perDay) - 6) / 3)
        let hex = level < 0.34 ? yellow : level < 0.67 ? orange : red
        return tint(hex, depth: depth)
    }
}

extension Safety {
    var symbol: String {
        switch self {
        case .regenerable: "arrow.triangle.2.circlepath"
        case .caution: "exclamationmark.triangle"
        case .protected: "lock.fill"
        case .unknown: "questionmark.circle"
        }
    }
}

/// 色だけに頼らず、記号と文字も付ける
struct SafetyBadge: View {
    let level: Safety
    var body: some View {
        Label(level.rawValue, systemImage: level.symbol)
            .font(.caption)
            .foregroundStyle(Palette.safety(level))
    }
}

/// 図の四角。外側ほど大きく丸め、内側は余白の分だけ小さくして同心にする
func cellPath(_ rect: CGRect, depth: Int) -> Path {
    Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: CGFloat(max(5, 12 - depth * 4)),
         style: .continuous)
}

/// 枠の中に名前とサイズを書く。入らなければ省く
func drawLabel(_ context: GraphicsContext, _ name: String, _ detail: String?, in rect: CGRect) {
    guard rect.width > 46, rect.height > 18 else { return }
    var clipped = context
    clipped.clip(to: Path(rect.insetBy(dx: 4, dy: 2)))
    clipped.draw(Text(name).font(.caption).bold().foregroundStyle(Palette.ink),
                 at: CGPoint(x: rect.minX + 8, y: rect.minY + 5), anchor: .topLeading)
    if let detail, rect.height > 34 {
        clipped.draw(Text(detail).font(.caption2).foregroundStyle(Palette.ink),
                     at: CGPoint(x: rect.minX + 8, y: rect.minY + 20), anchor: .topLeading)
    }
}

func rateText(_ perDay: Double?) -> String {
    guard let perDay else { return "—" }
    if abs(perDay) < 1_000_000 { return "±0" }
    return (perDay > 0 ? "+" : "−") + ByteFormat.string(Int64(abs(perDay))) + "/日"
}

func dateText(_ time: Int64) -> String {
    time > 0 ? Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .numeric, time: .omitted) : "—"
}
