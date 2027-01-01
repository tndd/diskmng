import DiskmngCore
import SwiftUI

/// ボリュームの内訳。消せる量が目立つように、使用中は沈んだ色にする
@MainActor private func capacityParts(_ look: CapacityLook, _ theme: Theme) -> [(name: String, size: Int64, color: Color)] {
    [("使用中", look.other, theme.quiet),
     ("すぐ消せる", look.easy, Palette.safetyTone(.regenerable)),
     ("要確認", look.caution, Palette.safetyTone(.caution)),
     ("空き", look.free, .primary.opacity(0.1))]
}

struct CapacityRing: View {
    @Environment(AppModel.self) private var model
    /// 12時の位置から描かれていく度合い
    @State private var shown: Double
    let look: CapacityLook

    /// 描かれていく動きは、前に見せた値がない初回だけにする
    init(look: CapacityLook, appearing: Bool) {
        self.look = look
        _shown = State(initialValue: appearing ? 0 : 1)
    }

    var body: some View {
        let parts = capacityParts(look, model.theme), all = Double(max(1, look.total))
        ZStack {
            ForEach(parts.indices, id: \.self) { index in
                let start = Double(parts[..<index].reduce(0) { $0 + $1.size }) / all
                let end = start + Double(parts[index].size) / all
                // 隣との間に少し隙間を空ける
                Circle().trim(from: (start + 0.003) * shown, to: max(start + 0.003, end - 0.003) * shown)
                    .stroke(parts[index].color, lineWidth: 20)
                    .opacity(parts[index].size > 0 ? 1 : 0)
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(10)
        .onAppear { withAnimation(.smooth(duration: 1.1)) { shown = 1 } }
        .frame(width: 156, height: 156)
        .overlay {
            VStack(spacing: 0) {
                Text("空き").font(.caption).foregroundStyle(.secondary)
                Text(ByteFormat.string(look.free)).font(.title3.bold()).monospacedDigit()
                    .contentTransition(.numericText())
                Text("/ \(ByteFormat.string(look.total))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

struct CapacityLegend: View {
    @Environment(AppModel.self) private var model
    let look: CapacityLook
    /// 候補を集め終わるまでは、0 と見間違えないように伏せる
    let ready: Bool

    var body: some View {
        HStack(spacing: 18) {
            ForEach(capacityParts(look, model.theme), id: \.name) { part in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(part.color).frame(width: 8, height: 8)
                        Text(part.name).foregroundStyle(.secondary)
                    }
                    Text(ready || part.name == "空き" ? ByteFormat.string(part.size) : "—").fontWeight(.medium).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
        }
        .font(.callout)
        .help((model.tree?.unreadableCount).map { $0 > 0 ? "権限がなく測れなかったフォルダ: \($0.formatted())か所" : "" } ?? "")
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
