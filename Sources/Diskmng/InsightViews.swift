import DiskmngCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var candidates: [Candidate]?
    @State private var selected = Set<String>()
    @State private var confirmPermanent = false

    private var chosen: [Candidate] { (candidates ?? []).filter { selected.contains($0.id) } }

    private func total(_ list: [Candidate]) -> Int64 { list.reduce(0) { $0 + $1.size } }

    var body: some View {
        let list = candidates ?? []
        let regenerable = list.filter { $0.level == .regenerable }
        let caution = list.filter { $0.level != .regenerable }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !model.hasFullDiskAccess { AccessNotice() }
                if candidates == nil {
                    ProgressView("消せるものを探しています").frame(maxWidth: .infinity)
                } else {
                    Text(list.isEmpty ? "大きな候補は見つかりませんでした"
                         : "\(ByteFormat.string(total(list))) を空けられそうです")
                        .font(.title.bold())
                }
                if let volume = model.volume {
                    CapacityBar(volume: volume, regenerable: total(regenerable), caution: total(caution))
                }
                group("作り直されるもの", "消しても自動で戻る", regenerable)
                group("確認してから", "失うものがあり得る", caution)
                anomalies
            }
            .frame(maxWidth: 780)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !chosen.isEmpty { bar }
        }
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            guard let tree = model.tree else { return }
            let rules = model.rules
            let found = await Task.detached { Cleanup.candidates(tree, rules: rules) }.value
            candidates = found
            selected = Set(found.filter { $0.level == .regenerable }.map(\.id))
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
                get: { selected.contains(candidate.id) },
                set: { if $0 { selected.insert(candidate.id) } else { selected.remove(candidate.id) } })
            ) {
                VStack(alignment: .leading) {
                    Text(candidate.title)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            SafetyBadge(level: candidate.level)
            Text(ByteFormat.string(candidate.size)).bold().monospacedDigit().frame(width: 80, alignment: .trailing)
            Button("場所を見る", systemImage: "arrow.right.circle") {
                if let path = candidate.paths.first { model.reveal(path: path) }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .contextMenu { ItemMenu(paths: candidate.paths) }
    }

    private var anomalies: some View {
        Card {
            Text("気になる増え方").bold()
            if model.report.anomalies.isEmpty {
                Text(model.report.interval == nil
                     ? "比較できる記録がまだありません。1時間以上あけて開くと表示されます。"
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
            Button("完全に削除…", role: .destructive) { confirmPermanent = true }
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
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// ボリュームの内訳
struct CapacityBar: View {
    let volume: VolumeInfo
    let regenerable: Int64
    let caution: Int64

    var body: some View {
        let parts: [(String, Int64, Color)] = [
            ("使用中", max(0, volume.used - regenerable - caution), .gray),
            ("消しやすい", regenerable, .green),
            ("要確認", caution, .orange),
            ("空き", volume.free, Color.gray.opacity(0.2)),
        ]
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(parts, id: \.0) { part in
                        part.2.frame(width: geometry.size.width * Double(part.1) / Double(max(1, volume.total)))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            HStack(spacing: 16) {
                ForEach(parts, id: \.0) { part in
                    HStack(spacing: 4) {
                        Circle().fill(part.2).frame(width: 8, height: 8)
                        Text("\(part.0) \(ByteFormat.string(part.1))")
                    }
                }
                Spacer()
                Text("全体 \(ByteFormat.string(volume.total))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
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
