import DiskmngCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmPermanent = false
    @State private var confirmEmpty = false
    /// 輪と数字に今出している内訳。まだ出していなければ nil
    @State private var drawn: CapacityLook?

    /// 集め終わった今の内訳
    private var current: CapacityLook? {
        guard let volume = model.volume, let list = model.candidates else { return nil }
        return CapacityLook(total: volume.total, free: volume.free,
                            easy: total(list.filter { $0.level == .regenerable }),
                            caution: total(list.filter { $0.level != .regenerable }))
    }

    private var chosen: [Candidate] { (model.candidates ?? []).filter { model.picked.contains($0.id) } }

    private func total(_ list: [Candidate]) -> Int64 { list.reduce(0) { $0 + $1.size } }

    var body: some View {
        let list = model.candidates ?? []
        // 集めている間は、前回見せた値のままにする
        let last = model.lastCapacity
        let look = drawn ?? last ?? model.volume.map {
            CapacityLook(total: $0.total, free: $0.free, easy: 0, caution: 0)
        }
        let regenerable = list.filter { $0.level == .regenerable }
        let caution = list.filter { $0.level != .regenerable }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(look, ready: drawn != nil || last != nil)
                trashCard
                group("すぐ消せるもの", "消しても必要な時に自動で作り直されます", regenerable)
                group("確認してから消すもの", "失うものがあり得ます。中身を見て選んでください", caution)
                anomalies
                if !model.hasFullDiskAccess { AccessNotice() }
            }
            .frame(maxWidth: 820)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !chosen.isEmpty { bar }
        }
        .modifier(EmptyTrashDialog(isPresented: $confirmEmpty))
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            await model.collectCandidates()
        }
        .onChange(of: current, initial: true) { _, new in
            if let new { draw(new) }
        }
    }

    /// 前に見せた内訳から、見て分かるほど変わった時だけ動かす
    private func draw(_ new: CapacityLook) {
        if let old = drawn ?? model.lastCapacity, !new.moved(from: old) {
            drawn = new
        } else {
            withAnimation(.smooth(duration: 1.1)) { drawn = new }
        }
        model.lastCapacity = new
    }

    private func hero(_ look: CapacityLook?, ready: Bool) -> some View {
        let easy = look?.easy ?? 0, caution = look?.caution ?? 0
        return Card {
            HStack(spacing: 28) {
                if let look {
                    CapacityRing(look: look, appearing: !ready)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if !ready {
                        ProgressView("消せるものを集計しています").controlSize(.small)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(easy > 0 ? "\(ByteFormat.string(easy)) をすぐに空けられます"
                                 : "すぐ消せる大きなものはありません")
                                .font(.title.bold())
                                .contentTransition(.numericText())
                            if caution > 0 {
                                Text("中身を確認すれば、さらに \(ByteFormat.string(caution))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let look {
                        CapacityLegend(look: look, ready: ready)
                    }
                    if let count = model.tree?.unreadableCount, count > 0 {
                        Text("権限がなく測れなかったフォルダが \(count.formatted()) か所あります")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
        }
    }

    @ViewBuilder private var trashCard: some View {
        if let size = model.trashSize, size > 0 {
            Card {
                HStack(spacing: 12) {
                    IconTile(symbol: "trash.fill", color: model.theme.mark(3))
                    VStack(alignment: .leading) {
                        Text("ゴミ箱に \(ByteFormat.string(size)) あります").bold()
                        Text("空にするまで、空き容量は増えません").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("中を見る") { NSWorkspace.shared.open(URL(fileURLWithPath: TrashBin().path)) }
                    Button("空にする…") { confirmEmpty = true }.disabled(model.isBusy || model.isEmptyingTrash)
                }
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ note: String, _ list: [Candidate]) -> some View {
        if !list.isEmpty {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).bold()
                    Text(note).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(ByteFormat.string(total(list))).bold().monospacedDigit()
                }
                ForEach(list) { candidate in
                    Divider()
                    row(candidate)
                }
            }
        }
    }

    private func row(_ candidate: Candidate) -> some View {
        let detail = candidate.paths.count > 1 ? "\(candidate.detail)・\(candidate.paths.count)か所" : candidate.detail
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { model.picked.contains(candidate.id) },
                set: { if $0 { model.picked.insert(candidate.id) } else { model.picked.remove(candidate.id) } })
            ) {
                HStack(spacing: 10) {
                    IconTile(symbol: symbol(candidate), color: model.theme.mark(candidate.level == .regenerable ? 1 : 2))
                    VStack(alignment: .leading) {
                        Text(candidate.title)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .toggleStyle(RoundCheckStyle())
            Spacer()
            Text(ByteFormat.string(candidate.size)).bold().monospacedDigit().frame(width: 80, alignment: .trailing)
            Button("場所を見る", systemImage: "arrow.right.circle") {
                if let path = candidate.paths.first { model.reveal(path: path) }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .contextMenu { ItemMenu(paths: candidate.paths) }
    }

    private func symbol(_ candidate: Candidate) -> String {
        let path = candidate.paths.first ?? ""
        if candidate.id == "logs" { return "doc.text.fill" }
        if candidate.id == "downloads" { return "arrow.down.circle.fill" }
        if path.contains("CoreSimulator") || path.hasSuffix("/avd") { return "iphone" }
        if path.contains("/Xcode/") { return "hammer.fill" }
        return candidate.id == "caches" ? "internaldrive.fill" : "shippingbox.fill"
    }

    private var anomalies: some View {
        Card {
            Text("気になる増え方").bold()
            if model.report.anomalies.isEmpty {
                Text(model.report.interval == nil
                     ? "比較できる記録がまだありません。1時間以上あけてスキャンすると表示されます。"
                     : "異常な増え方は見つかりませんでした。")
                .foregroundStyle(.secondary)
            }
            ForEach(model.report.anomalies) { anomaly in
                Divider()
                AnomalyRow(anomaly: anomaly)
            }
        }
    }

    private var bar: some View {
        ActionBar {
            Text("\(chosen.count)件を選択中 / \(ByteFormat.string(total(chosen)))").font(.headline)
            Spacer()
            PermanentMenu { confirmPermanent = true }
            Button("ゴミ箱に入れる") { remove(permanently: false) }.buttonStyle(PillStyle(prominent: true))
        }
        .disabled(model.isScanning)
        .confirmationDialog("\(chosen.count)件を完全に削除しますか?", isPresented: $confirmPermanent) {
            Button("完全に削除", role: .destructive) { remove(permanently: true) }
        } message: {
            Text("この操作は取り消せません。\n" + chosen.map(\.title).joined(separator: "、"))
        }
    }

    private func remove(permanently: Bool) {
        let items = model.cartItems(chosen.flatMap(\.paths))
        guard !items.isEmpty else { return }
        Task { await model.remove(items, permanently: permanently) }
    }
}

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color.white.opacity(0.06) : .white, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
    }
}

/// 色の付いた角丸の記号
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size / 2, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// ボリュームの内訳。テーマの色で塗り分ける
@MainActor private func capacityParts(_ look: CapacityLook, _ theme: Theme) -> [(name: String, size: Int64, color: Color)] {
    [("使用中", look.other, theme.mark(0)),
     ("すぐ消せる", look.easy, theme.mark(1)),
     ("要確認", look.caution, theme.mark(2)),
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
                }
            }
        }
        .font(.callout)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct AnomalyRow: View {
    @Environment(AppModel.self) private var model
    let anomaly: Anomaly

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading) {
                Text("\(anomaly.kind.rawValue): \(Paths.display(anomaly.path))").lineLimit(1).truncationMode(.middle)
                Text(anomaly.evidence).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("表示") { model.reveal(path: anomaly.path) }
        }
    }
}

struct DeveloperView: View {
    @Environment(AppModel.self) private var model
    @State private var oldOnly = false
    @State private var selection = Set<String>()
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var found: [DeveloperArtifact]?

    private var artifacts: [DeveloperArtifact] {
        let limit = Int64(Date().timeIntervalSince1970) - Cleanup.staleAge
        return (found ?? []).filter { !oldOnly || $0.touched < limit }
    }

    var body: some View {
        let list = artifacts
        let chosen = list.filter { selection.contains($0.id) }
        let largest = Double(list.first?.size ?? 1)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(ByteFormat.string(list.reduce(0) { $0 + $1.size })).font(.title.bold()).monospacedDigit()
                Text("\(list.count)件の生成物とキャッシュ").foregroundStyle(.secondary)
                Spacer()
                FilterChip(title: "半年以上触っていない", on: oldOnly) { oldOnly.toggle() }
                Button("再生成されるものを選ぶ") {
                    selection = Set(list.filter { $0.verdict.level == .regenerable }.map(\.id))
                }
                .disabled(list.isEmpty)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            if found == nil {
                ProgressView().frame(maxHeight: .infinity)
            } else if list.isEmpty {
                EmptyNote(symbol: "sparkles", title: "該当するフォルダはありません")
            } else {
                CardList(items: list, selection: $selection, paths: { [$0.path] }) { artifact in
                    row(artifact, largest: largest)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !chosen.isEmpty {
                ActionBar {
                    Text("\(chosen.count)件を選択中 / \(ByteFormat.string(chosen.reduce(0) { $0 + $1.size }))")
                        .font(.headline)
                    Spacer()
                    Button("選択を解除") { selection = [] }
                    Button("かごに入れる") {
                        model.add(paths: chosen.map(\.path))
                        selection = []
                    }
                    Button("ゴミ箱に入れる") {
                        let items = model.cartItems(chosen.map(\.path))
                        guard !items.isEmpty else { return }
                        Task { await model.remove(items, permanently: false) }
                    }
                    .buttonStyle(PillStyle(prominent: true))
                }
                .disabled(model.isBusy)
            }
        }
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            guard let tree = model.tree else { return }
            let rules = model.rules
            found = await Task.detached { Cleanup.artifacts(tree, rules: rules) }.value
        }
    }

    private func row(_ artifact: DeveloperArtifact, largest: Double) -> some View {
        let color = model.theme.mark(artifact.verdict.level == .regenerable ? 1 : 2)
        let name = (artifact.path as NSString).lastPathComponent
        let parent = ((artifact.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return HStack(spacing: 12) {
            IconTile(symbol: "shippingbox.fill", color: color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(parent) / \(name)").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text("\(Paths.short(artifact.path))・\(ageText(artifact.touched))に更新")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .help(artifact.verdict.reason)
            Spacer(minLength: 12)
            SafetyBadge(level: artifact.verdict.level)
            VStack(alignment: .trailing, spacing: 5) {
                Text(ByteFormat.string(artifact.size)).bold().monospacedDigit()
                SizeBar(share: Double(artifact.size) / largest, color: color).frame(width: 110)
            }
        }
    }
}
