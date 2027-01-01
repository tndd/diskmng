import DiskmngCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmPermanent = false
    @State private var confirmEmpty = false

    private var chosen: [Candidate] { (model.candidates ?? []).filter { model.picked.contains($0.id) } }

    private func total(_ list: [Candidate]) -> Int64 { list.reduce(0) { $0 + $1.size } }

    var body: some View {
        let list = model.candidates ?? []
        let regenerable = list.filter { $0.level == .regenerable }
        let caution = list.filter { $0.level != .regenerable }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(easy: total(regenerable), caution: total(caution))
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
    }

    private func hero(easy: Int64, caution: Int64) -> some View {
        Card {
            HStack(spacing: 28) {
                if let volume = model.volume {
                    CapacityRing(volume: volume, easy: easy, caution: caution)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if model.candidates == nil {
                        ProgressView("消せるものを集計しています").controlSize(.small)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(easy > 0 ? "\(ByteFormat.string(easy)) をすぐに空けられます"
                                 : "すぐ消せる大きなものはありません")
                                .font(.title.bold())
                            if caution > 0 {
                                Text("中身を確認すれば、さらに \(ByteFormat.string(caution))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let volume = model.volume {
                        CapacityLegend(volume: volume, easy: easy, caution: caution, ready: model.candidates != nil)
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
                .padding(.leading, 4)
            }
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
            Button("ゴミ箱に入れる") { remove(permanently: false) }.buttonStyle(.borderedProminent)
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

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// ボリュームの内訳。テーマの色で塗り分ける
@MainActor private func capacityParts(
    _ volume: VolumeInfo, _ easy: Int64, _ caution: Int64, _ theme: Theme
) -> [(name: String, size: Int64, color: Color)] {
    [("使用中", max(0, volume.used - easy - caution), theme.mark(0)),
     ("すぐ消せる", easy, theme.mark(1)),
     ("要確認", caution, theme.mark(2)),
     ("空き", volume.free, .primary.opacity(0.1))]
}

struct CapacityRing: View {
    @Environment(AppModel.self) private var model
    let volume: VolumeInfo
    let easy: Int64
    let caution: Int64

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2), width: CGFloat = 20
            let radius = min(size.width, size.height) / 2 - width / 2
            var start = -90.0
            for part in capacityParts(volume, easy, caution, model.theme) where part.size > 0 {
                let sweep = Double(part.size) / Double(max(1, volume.total)) * 360
                var path = Path()
                // 隣との間に少し隙間を空ける
                path.addArc(center: center, radius: radius, startAngle: .degrees(start + 1),
                            endAngle: .degrees(start + max(1.5, sweep - 1)), clockwise: false)
                context.stroke(path, with: .color(part.color), lineWidth: width)
                start += sweep
            }
        }
        .frame(width: 156, height: 156)
        .overlay {
            VStack(spacing: 0) {
                Text("空き").font(.caption).foregroundStyle(.secondary)
                Text(ByteFormat.string(volume.free)).font(.title3.bold()).monospacedDigit()
                Text("/ \(ByteFormat.string(volume.total))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

struct CapacityLegend: View {
    @Environment(AppModel.self) private var model
    let volume: VolumeInfo
    let easy: Int64
    let caution: Int64
    /// 候補を集め終わるまでは、0 と見間違えないように伏せる
    let ready: Bool

    var body: some View {
        HStack(spacing: 18) {
            ForEach(capacityParts(volume, easy, caution, model.theme), id: \.name) { part in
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

struct PathRow: View {
    @Environment(AppModel.self) private var model
    let path: String
    let title: String
    let detail: String

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).lineLimit(1).truncationMode(.middle)
                Text(Paths.display(path)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            SafetyBadge(level: model.verdict(path).level)
            Text(detail).monospacedDigit()
            Button("表示") { model.reveal(path: path) }
        }
        .contextMenu { ItemMenu(paths: [path]) }
    }
}

struct GrowthView: View {
    @Environment(AppModel.self) private var model
    @State private var writers: [Writer]?
    @State private var sampling = false

    /// 記録がない間の推定。直近7日に作られたファイルが集まる場所
    private var estimates: [DirNode] {
        guard let tree = model.tree else { return [] }
        var result: [DirNode] = []
        func visit(_ node: DirNode) {
            guard node.recent >= 100_000_000 else { return }
            let heavy = node.children.filter { $0.recent >= 100_000_000 }
            if Double(heavy.reduce(0) { $0 + $1.recent }) >= Double(node.recent) * 0.8 {
                heavy.forEach(visit)
            } else {
                result.append(node)
            }
        }
        visit(tree)
        return Array(result.sorted { $0.recent > $1.recent }.prefix(20))
    }

    var body: some View {
        Form {
            if let interval = model.report.interval {
                SwiftUI.Section("前回の記録からの増加(\(String(format: "%.1f", interval / 86_400))日間の平均)") {
                    if model.report.items.isEmpty {
                        Text("100MB 以上増えた場所はありません。").foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.report.items.prefix(30))) { item in
                        PathRow(path: item.path, title: (item.path as NSString).lastPathComponent,
                                detail: "+\(ByteFormat.string(item.delta))(\(rateText(item.perDay)))")
                    }
                }
            } else {
                SwiftUI.Section("直近7日に増えた量(推定)") {
                    Text("比較できる記録がないため、ファイルの作成日から推定しています。削除された分は分かりません。")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(estimates, id: \.path) { node in
                        PathRow(path: node.path, title: node.name, detail: "約 \(ByteFormat.string(node.recent))")
                    }
                }
            }
            SwiftUI.Section("今書き込んでいるプロセス(参考)") {
                Button(sampling ? "調べています…" : "3秒間調べる") {
                    sampling = true
                    Task {
                        writers = await Writers.sample()
                        sampling = false
                    }
                }
                .disabled(sampling)
                if let writers {
                    if writers.isEmpty { Text("目立った書き込みはありません。").foregroundStyle(.secondary) }
                    ForEach(writers) { writer in
                        LabeledContent("\(writer.name) (\(writer.pid))", value: ByteFormat.string(writer.bytes))
                    }
                    Text("書き込み量は増加量と一致しません。権限のないプロセスは含まれません。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct DeveloperView: View {
    @Environment(AppModel.self) private var model
    @State private var oldOnly = false
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var found: [DeveloperArtifact]?

    private var artifacts: [DeveloperArtifact] {
        let limit = Int64(Date().timeIntervalSince1970) - Cleanup.staleAge
        return (found ?? []).filter { !oldOnly || $0.touched < limit }
    }

    var body: some View {
        let list = artifacts
        VStack(spacing: 0) {
            HStack {
                Toggle("半年以上触っていないものだけ", isOn: $oldOnly)
                Spacer()
                Text("\(list.count)件 / \(ByteFormat.string(list.reduce(0) { $0 + $1.size }))")
                Button("再生成されるものをすべてかごへ") {
                    model.add(paths: list.filter { $0.verdict.level == .regenerable }.map(\.path))
                }
                .disabled(list.isEmpty)
            }
            .padding(12)
            if found == nil {
                ProgressView("探しています").frame(maxHeight: .infinity)
            } else if list.isEmpty {
                ContentUnavailableView("該当するフォルダはありません", systemImage: "hammer")
                    .frame(maxHeight: .infinity)
            } else {
                List(list) { artifact in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(Paths.display(artifact.path)).lineLimit(1).truncationMode(.middle)
                            Text("\(artifact.verdict.reason)・最終更新 \(dateText(artifact.touched))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        SafetyBadge(level: artifact.verdict.level)
                        Text(ByteFormat.string(artifact.size)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        Button("かごへ", systemImage: "basket") { model.add(paths: [artifact.path]) }
                            .labelStyle(.iconOnly)
                    }
                    .contextMenu { ItemMenu(paths: [artifact.path]) }
                }
            }
        }
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            guard let tree = model.tree else { return }
            let rules = model.rules
            found = await Task.detached { Cleanup.artifacts(tree, rules: rules) }.value
        }
    }
}
