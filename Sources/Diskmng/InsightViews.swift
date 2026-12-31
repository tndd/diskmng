import DiskmngCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if !model.hasFullDiskAccess { AccessNotice() }
            if let volume = model.volume, let tree = model.tree {
                SwiftUI.Section("ボリューム") {
                    Gauge(value: Double(volume.used), in: 0...Double(max(1, volume.total))) {
                        Text("使用中 \(ByteFormat.string(volume.used)) / \(ByteFormat.string(volume.total))")
                    }
                    .gaugeStyle(.accessoryLinearCapacity)
                    LabeledContent("空き", value: ByteFormat.string(volume.free))
                    LabeledContent("走査した合計", value: ByteFormat.string(tree.size))
                    if tree.path == Paths.dataVolume {
                        LabeledContent("システム・スナップショット・パージ可能・未計測",
                                       value: ByteFormat.string(max(0, volume.used - tree.size)))
                    }
                }
            }
            SwiftUI.Section("気になる増え方") {
                if model.report.anomalies.isEmpty {
                    Text(model.report.interval == nil
                         ? "比較できる記録がまだありません。1時間以上あけて開くと表示されます。"
                         : "異常な増え方は見つかりませんでした。")
                    .foregroundStyle(.secondary)
                }
                ForEach(model.report.anomalies) { AnomalyRow(anomaly: $0) }
            }
            SwiftUI.Section("大きい項目") {
                ForEach(Array(model.items.prefix(8))) { item in
                    PathRow(path: item.path, title: item.name, detail: ByteFormat.string(item.size))
                }
            }
        }
        .formStyle(.grouped)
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
    struct Artifact: Identifiable, Sendable {
        var path: String
        var size: Int64
        var touched: Int64
        var verdict: Verdict
        var id: String { path }
    }

    @Environment(AppModel.self) private var model
    @State private var oldOnly = false
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var found: [Artifact]?

    private var artifacts: [Artifact] {
        let limit = Int64(Date().timeIntervalSince1970) - 180 * 86_400
        return (found ?? []).filter { !oldOnly || $0.touched < limit }
    }

    nonisolated private static func collect(_ tree: DirNode, rules: SafetyRules) -> [Artifact] {
        var result: [Artifact] = []
        tree.walk { node in
            guard let verdict = rules.developerArtifact(Paths.display(node.path)) else { return true }
            // 生成物自身を除いた、プロジェクトの最終更新
            let parent = node.parent
            let touched = max(parent?.ownModified ?? node.modified,
                              parent?.children.filter { $0 !== node }.map(\.modified).max() ?? 0)
            if node.size >= 10_000_000 {
                result.append(Artifact(path: node.path, size: node.size, touched: touched, verdict: verdict))
            }
            return false
        }
        return result.sorted { $0.size > $1.size }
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
            found = await Task.detached { Self.collect(tree, rules: rules) }.value
        }
    }
}
