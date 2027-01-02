import AppKit
import SwiftUI

/// アプリ全体の配色。図の色、強調色、サイドバーのアイコンに使う
enum Theme: String, CaseIterable, Identifiable {
    case standard, indigo, dusk, mineral, spaceGray, sunset
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "スタンダード"
        case .indigo: "藍"
        case .dusk: "すみれ"
        case .mineral: "青磁"
        case .spaceGray: "スペースグレイ"
        case .sunset: "サンセット"
        }
    }

    /// 図の色。大きいフォルダから順に割り当てるので、先頭が一番大きいフォルダの色になる。
    /// 割り当ては番号で保存しているので、数はどのテーマでも同じにする。
    /// どれも鉱物の顔料くらいの弱い色合いにする
    var branches: [Int] {
        switch self {
        // 鉱物の色: 藍銅鉱、孔雀石、黄土、辰砂と、その明るい色。アプリアイコンの輪も同じ並び
        case .standard: [0x4558B0, 0x3F9C8A, 0xDFB268, 0x9E4147, 0x8AA2E4, 0xB2DDCB, 0xD9A0B4]
        case .indigo: [0x5F6DBC, 0x77BCC4, 0xA87FBE, 0x2F3A72, 0x8FB4DC, 0xCDB8DF, 0x2E6B7E]
        case .dusk: [0x5A4A8C, 0xC0637F, 0xE2AC8A, 0x5B88B5, 0xA995C9, 0xDDB3C0, 0xA8C0DC]
        case .mineral: [0x3E8E86, 0xC98B4A, 0x6E7FB0, 0xB0655C, 0x8FB8A8, 0xD9B98A, 0xA3ADC9]
        case .spaceGray: [0x474A53, 0x7C9CC4, 0x4F7D69, 0xC9AE78, 0x8B7599, 0xA5625F, 0xADB1B9]
        case .sunset: [0x934056, 0xCC7A52, 0xE4C17E, 0x5F4778, 0xD79BA2, 0xEBC6A6, 0xB3A0C4]
        }
    }

    /// 強調色(明るい外観、暗い外観)。図の色の一番目が文字や暗い地に向かないものは、別に決める
    private var accents: (light: Int, dark: Int) {
        switch self {
        case .standard: (0x4F5FE0, 0x6474F2)
        case .indigo: (0x5F6DBC, 0x7381D0)
        case .dusk: (0x6B58A0, 0x8B78C0)
        case .mineral: (0x35807A, 0x3E958C)
        case .spaceGray: (0x4F6F99, 0x6488B8)
        case .sunset: (0x9E4660, 0xBC6078)
        }
    }

    var accent: Color { Color(light: accents.light, dark: accents.dark) }

    /// 強調色を地に沈めた色。「使用中」のように、量は大きいが主役ではないものに使う
    var quiet: Color {
        Color(light: blend(accents.light, into: 0xD5D7E2, 0.38), dark: blend(accents.dark, into: 0x3A3A42, 0.45))
    }

    /// 画面ごとの目印に使う色
    func mark(_ index: Int) -> Color { Color(mark: branches[index % branches.count]) }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system = "システムに合わせる", light = "ライト", dark = "ダーク"
    var id: String { rawValue }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

private func luminance(_ hex: Int) -> Double {
    func linear(_ shift: Int) -> Double {
        let value = Double(hex >> shift & 0xFF) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
}

private func blend(_ top: Int, into base: Int, _ amount: Double) -> Int {
    [16, 8, 0].reduce(0) { result, shift in
        let value = Double(top >> shift & 0xFF) * amount + Double(base >> shift & 0xFF) * (1 - amount)
        return result | Int(value.rounded()) << shift
    }
}

extension Color {
    /// 細い線や帯に使う色。濃い色は暗い地の上で沈むので、少し明るくする
    init(mark hex: Int) {
        self.init(light: hex, dark: luminance(hex) < 0.2 ? blend(0xFFFFFF, into: hex, 0.3) : hex)
    }

    /// 外観の明暗に合わせて切り替わる色
    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// 塗りと、その上に載せる文字の色
struct Fill {
    var color: Color
    /// 同じものを一覧で示す時の、記号や帯の色
    var mark: Color
    var ink: Color

    /// 深い階層ほど白を少し混ぜて、親と区別する
    init(_ hex: Int, depth: Int = 0) {
        let white = [0, 0.12, 0.22][min(depth, 2)]
        func channel(_ shift: Int) -> Double {
            let value = Double(hex >> shift & 0xFF) / 255
            return value + (1 - value) * white
        }
        mark = Color(mark: hex)
        let r = channel(16), g = channel(8), b = channel(0)
        color = Color(.sRGB, red: r, green: g, blue: b)
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        // 白い文字とのコントラストが 3 を切る明るさなら、黒に近い文字にする
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        ink = luminance < 0.3 ? .white : Color(hex: 0x1F2328)
    }
}
