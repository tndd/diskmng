import AppKit
import SwiftUI

/// アプリ全体の配色。図の色、強調色、サイドバーのアイコンに使う
enum Theme: String, CaseIterable, Identifiable {
    case standard, vivid, spaceGray, ocean, sunset
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "スタンダード"
        case .vivid: "ビビッド"
        case .spaceGray: "スペースグレイ"
        case .ocean: "オーシャン"
        case .sunset: "サンセット"
        }
    }

    /// 図の色。大きいフォルダから順に割り当てるので、先頭が一番大きいフォルダの色になる。
    /// 割り当ては番号で保存しているので、数はどのテーマでも同じにする
    var branches: [Int] {
        switch self {
        // 鉱物の色: 藍銅鉱、孔雀石、黄土、辰砂と、その明るい色。アプリアイコンの輪も同じ並び
        case .standard: [0x4558B0, 0x3F9C8A, 0xDFB268, 0x9E4147, 0x8AA2E4, 0xB2DDCB, 0xD9A0B4]
        // 6色と灰色
        case .vivid: [0x3A86FF, 0x5FD068, 0xF9BB2D, 0xF0506A, 0x6460E6, 0x7CC4E0, 0x8E96A3]
        case .spaceGray: [0x4E5058, 0x0A7AE6, 0x1FA33C, 0xD97F00, 0xA64FD0, 0xDE473F, 0xB89B00]
        case .ocean: [0x1565C0, 0x00838F, 0x26A69A, 0x5C6BC0, 0x4FC3F7, 0x80CBC4, 0x9FA8DA]
        case .sunset: [0xD8436B, 0xF0803C, 0xF6B73C, 0x8E4EC6, 0xF29CB0, 0xF7B98B, 0xC3A1E0]
        }
    }

    /// 強調色(明るい外観、暗い外観)。スタンダードは図の色と分けて、藍にする
    private var accents: (light: Int, dark: Int) {
        switch self {
        case .standard: (0x4F5FE0, 0x6474F2)
        case .spaceGray: (branches[1], branches[1])
        default: (branches[0], branches[0])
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

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var records = UsageRecorder.isEnabled
    @State private var problem: String?

    /// 切り替えに失敗したら、実際の状態に戻して理由を出す
    private func setRecords(_ on: Bool) {
        problem = nil
        do { try UsageRecorder.setEnabled(on) } catch { problem = error.localizedDescription }
        records = UsageRecorder.isEnabled
        if on, UsageRecorder.needsApproval {
            problem = "システム設定の「一般 > ログイン項目と機能拡張」で diskmng を許可してください"
        }
    }

    var body: some View {
        @Bindable var model = model
        Form {
            SwiftUI.Section("テーマ") {
                HStack(spacing: 12) {
                    ForEach(Theme.allCases) { theme in
                        Button { model.theme = theme } label: { swatch(theme) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(model.theme == theme ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity)
                Picker("外観", selection: $model.appearance) {
                    ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            SwiftUI.Section("スキャン") {
                Toggle(isOn: $model.scanOnLaunch) {
                    Text("起動時に自動でスキャンする")
                    Text("オフの場合は前回の結果をすぐに表示し、スキャンは自分で始めます。")
                }
                Toggle(isOn: Binding(get: { records }, set: { setRecords($0) })) {
                    Text("アプリを閉じている間も、使用量を記録する")
                    Text("1時間ごとに空き容量の数字だけを書いて、すぐ終わります。スキャンはせず、常駐もしません。")
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
        .tint(model.theme.accent)
    }

    private func swatch(_ theme: Theme) -> some View {
        let selected = model.theme == theme
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<(theme == .vivid ? 6 : 4), id: \.self) { theme.mark($0) }
            }
            .frame(width: 80, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? theme.accent : .clear, lineWidth: 2)
            }
            Label(theme.title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.caption)
                .foregroundStyle(selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
    }
}
