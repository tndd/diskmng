import DiskmngCore
import SwiftUI

enum Palette {
    /// 枝ごとの色。深い階層ほど薄くする(ダークモードでは明るくする)
    private static let tints: [(light: [Int], dark: [Int])] = [
        ([0x9CC3F5, 0xC4DBF9, 0xE6F0FD], [0x254A78, 0x2F5C93, 0x3A6DAC]),
        ([0x8FD6C4, 0xBDE7DC, 0xE2F5F0], [0x1D5A4C, 0x256C5C, 0x2E7D6C]),
        ([0xF4BD8A, 0xF9D8BA, 0xFDEEE0], [0x74431C, 0x8B5324, 0x9F622E]),
        ([0xC9B2EE, 0xDDCFF5, 0xF0EAFB], [0x4C3580, 0x5D4398, 0x6D51AD]),
        ([0xF2AECB, 0xF8CFE0, 0xFCEBF2], [0x78294F, 0x8F3561, 0xA44273]),
        ([0xCFD58A, 0xE1E5B6, 0xF2F3DC], [0x53591E, 0x646B28, 0x747C33]),
    ]
    private static let neutral = (light: [0xCACAD0, 0xDCDCE0, 0xEDEDF0], dark: [0x48484E, 0x57575E, 0x66666E])

    private static func color(_ hex: Int) -> NSColor {
        NSColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func adaptive(_ tint: (light: [Int], dark: [Int]), depth: Int) -> Color {
        let level = min(depth, 2)
        let light = tint.light[level], dark = tint.dark[level]
        return Color(nsColor: NSColor(name: nil) {
            color($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }

    static func branch(_ index: Int, depth: Int) -> Color { adaptive(tints[index % tints.count], depth: depth) }
    static func rest(depth: Int) -> Color { adaptive(neutral, depth: depth) }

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
        guard let perDay, perDay > 1_000_000 else { return .gray }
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
    clipped.draw(Text(name).font(.caption).bold().foregroundStyle(.primary),
                 at: CGPoint(x: rect.minX + 8, y: rect.minY + 5), anchor: .topLeading)
    if let detail, rect.height > 34 {
        clipped.draw(Text(detail).font(.caption2).foregroundStyle(.primary),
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
