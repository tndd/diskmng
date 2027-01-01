import DiskmngCore
import SwiftUI

enum Palette {
    private static let green = 0x2FB583, amber = 0xF0A030, yellow = 0xF9BB2D, red = 0xE5483B, orange = 0xF08A24
    private static let gray = 0x8E9299

    static let branchCount = Theme.standard.branches.count
    static func branch(_ index: Int, theme: Theme, depth: Int) -> Fill {
        Fill(theme.branches[index % theme.branches.count], depth: depth)
    }
    static func rest(depth: Int) -> Fill { Fill(gray, depth: depth) }

    /// 安全度の色。意味を持つのでテーマで変えず、他の目印にも使わない
    static func safety(_ level: Safety) -> Color {
        switch level {
        case .regenerable: Color(light: 0x1F9268, dark: 0x3CC795)
        case .caution: Color(light: 0xC47A0A, dark: 0xF5AE45)
        case .protected: .red
        case .unknown: .gray
        }
    }

    /// 輪や帯のような広い塗りに使う、安全度の鮮やかな色。文字に使う safety は、明るい地では濃くしている
    static func safetyTone(_ level: Safety) -> Color { safetyFill(level, depth: 0).color }

    /// 図を安全度で塗る色
    static func safetyFill(_ level: Safety, depth: Int) -> Fill {
        let hex = switch level {
        case .regenerable: green
        case .caution: amber
        case .protected: red
        case .unknown: gray
        }
        return Fill(hex, depth: depth)
    }

    /// 1日あたりの増加量(バイト)で塗る色。1MB/日 を黄、1GB/日 以上を赤にする
    static func growthFill(_ perDay: Double?, depth: Int) -> Fill {
        guard let perDay, perDay > 1_000_000 else { return rest(depth: depth) }
        let level = min(1, (log10(perDay) - 6) / 3)
        let hex = level < 0.34 ? yellow : level < 0.67 ? orange : red
        return Fill(hex, depth: depth)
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
    /// 「要確認 2件」のように数を添える
    var count: Int?
    var body: some View {
        let color = level == .unknown ? Color.secondary : Palette.safety(level)
        Label(level.rawValue + (count.map { " \($0)件" } ?? ""), systemImage: level.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// 図の四角。外側ほど大きく丸め、内側は余白の分だけ小さくして同心にする
func cellPath(_ rect: CGRect, depth: Int) -> Path {
    Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: CGFloat(max(5, 12 - depth * 4)),
         style: .continuous)
}

/// 枠の中に名前とサイズを書く。入らなければ省く
func drawLabel(_ context: GraphicsContext, _ name: String, _ detail: String?, ink: Color,
               in rect: CGRect) {
    guard rect.width > 46, rect.height > 18 else { return }
    var clipped = context
    clipped.clip(to: Path(rect.insetBy(dx: 4, dy: 2)))
    clipped.draw(Text(name).font(.caption).bold().foregroundStyle(ink),
                 at: CGPoint(x: rect.minX + 8, y: rect.minY + 5), anchor: .topLeading)
    if let detail, rect.height > 34 {
        clipped.draw(Text(detail).font(.caption2).foregroundStyle(ink),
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

/// 「3か月前」のような、ざっくりした古さ
func ageText(_ time: Int64) -> String {
    time > 0 ? Date(timeIntervalSince1970: TimeInterval(time)).formatted(.relative(presentation: .numeric)) : "—"
}

/// 「3時間」「2日間」のような期間
func spanText(_ interval: TimeInterval) -> String {
    interval < 2 * 86_400 ? "\(Int((interval / 3600).rounded()))時間" : "\(Int((interval / 86_400).rounded()))日間"
}
