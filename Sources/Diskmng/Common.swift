import DiskmngCore
import SwiftUI

enum Palette {
    private static let colors: [Color] = [.blue, .teal, .green, .orange, .pink, .purple, .indigo, .brown, .cyan, .mint]

    static func branch(_ index: Int) -> Color { colors[index % colors.count].opacity(0.75) }

    static func safety(_ level: Safety) -> Color {
        switch level {
        case .regenerable: .green
        case .caution: .orange
        case .protected: .red
        case .unknown: .gray
        }
    }

    /// 1日あたりの増加量(バイト)
    static func growth(_ perDay: Double?) -> Color {
        guard let perDay, perDay > 1_000_000 else { return .gray.opacity(0.45) }
        // 1MB/日 を黄、1GB/日 以上を赤にする
        let level = min(1, (log10(perDay) - 6) / 3)
        return Color(hue: 0.15 * (1 - level), saturation: 0.85, brightness: 0.9)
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

/// 長方形の中に名前とサイズを書く。入らなければ省く
func drawLabel(_ context: GraphicsContext, _ name: String, _ detail: String?, in rect: CGRect) {
    guard rect.width > 46, rect.height > 18 else { return }
    var clipped = context
    clipped.clip(to: Path(rect.insetBy(dx: 4, dy: 2)))
    clipped.draw(Text(name).font(.caption).bold().foregroundStyle(.white),
                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 4), anchor: .topLeading)
    if let detail, rect.height > 34 {
        clipped.draw(Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.85)),
                     at: CGPoint(x: rect.minX + 6, y: rect.minY + 19), anchor: .topLeading)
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
