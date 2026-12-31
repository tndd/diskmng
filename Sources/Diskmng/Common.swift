import DiskmngCore
import SwiftUI

enum Palette {
    /// iPhone 5c の背面のような明るい色。ライトでもダークでも同じにする
    private static let branches = [0x5EC4EE, 0x9BD86A, 0xFF7A70, 0xF8E36B, 0xF4F3EF, 0xFFA8BC, 0xBFA9F2, 0xFFB865]
    private static let spaceGray = 0xA7A8AD
    /// 図の上の文字と枠。塗りが常に明るいので、外観によらず暗い色にする
    static let ink = Color.black.opacity(0.85)

    /// 深い階層ほど白を混ぜて薄くする
    private static func tint(_ hex: Int, depth: Int) -> Color {
        let white = [0, 0.35, 0.6][min(depth, 2)]
        func channel(_ shift: Int) -> Double {
            let value = Double(hex >> shift & 0xFF) / 255
            return value + (1 - value) * white
        }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }

    static func branch(_ index: Int, depth: Int) -> Color { tint(branches[index % branches.count], depth: depth) }
    static func rest(depth: Int) -> Color { tint(spaceGray, depth: depth) }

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
        case .regenerable: 0x9BD86A
        case .caution: 0xFFB865
        case .protected: 0xFF7A70
        case .unknown: spaceGray
        }
        return tint(hex, depth: depth)
    }

    /// 1日あたりの増加量(バイト)で塗る色。1MB/日 を黄、1GB/日 以上を赤にする
    static func growthFill(_ perDay: Double?, depth: Int) -> Color {
        guard let perDay, perDay > 1_000_000 else { return rest(depth: depth) }
        let level = min(1, (log10(perDay) - 6) / 3)
        let hex = level < 0.34 ? 0xF8E36B : level < 0.67 ? 0xFFB865 : 0xFF7A70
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
