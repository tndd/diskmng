import DiskmngCore
import SwiftUI

/// 開いてすぐ「何を消せるか」が分かる画面。選んだものは画面下の帯から消す
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    /// 輪と数字に今出している内訳。まだ出していなければ nil
    @State private var drawn: CapacityLook?

    private func total(_ group: Candidate.Group) -> Int64 {
        (model.candidates ?? []).filter { $0.group == group }.reduce(0) { $0 + $1.size }
    }

    /// 集め終わった今の内訳
    private var current: CapacityLook? {
        guard let volume = model.volume, model.candidates != nil else { return nil }
        return CapacityLook(total: volume.total, free: volume.free, easy: total(.easy), caution: total(.caution))
    }

    var body: some View {
        // 集めている間は、前回見せた値のままにする
        let last = model.lastCapacity
        let look = drawn ?? last ?? model.volume.map {
            CapacityLook(total: $0.total, free: $0.free, easy: 0, caution: 0)
        }
        VStack(spacing: 0) {
        HeaderRow(section: .overview) {}
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(look, ready: drawn != nil || last != nil).rises(0)
                trashCard.rises(1)
                CandidateGroup(title: "すぐ消せるもの", group: .easy).rises(2)
                CandidateGroup(title: "確認してから消すもの", group: .caution).rises(3)
                CandidateGroup(title: "使っているプロジェクトの生成物", group: .active).rises(4)
                if !model.report.anomalies.isEmpty { anomalies.transition(.opacity) }
                if !model.hasFullDiskAccess { AccessNotice().rises(5) }
            }
            .animation(soft(), value: late)
            .frame(maxWidth: 820)
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            BarSpace(section: .overview)
        }
        }
        .onChange(of: current, initial: true) { _, new in
            if let new { draw(new) }
        }
    }

    /// 候補とは別に、後から届くもの。変わった時は、下の並びごと滑らかに動かす
    private struct Late: Equatable {
        var trash: Int64?
        var note: ChangeNote?
        var anomalies: [String]
    }

    private var late: Late {
        Late(trash: model.trashSize, note: model.changeNote, anomalies: model.report.anomalies.map(\.id))
    }

    /// 輪をゆっくり動かすのは、前に見せた内訳から見て分かるほど変わった時だけにする
    private func draw(_ new: CapacityLook) {
        if let old = drawn ?? model.lastCapacity, !new.moved(from: old) {
            withAnimation(soft()) { drawn = new }
        } else {
            withAnimation(soft(1.1)) { drawn = new }
        }
        model.lastCapacity = new
    }

    private func hero(_ look: CapacityLook?, ready: Bool) -> some View {
        let easy = look?.easy ?? 0
        return Card {
            HStack(spacing: 28) {
                if let look { CapacityRing(look: look, appearing: !ready) }
                VStack(alignment: .leading, spacing: 10) {
                    if !ready {
                        HStack(spacing: 10) {
                            Orbit()
                            Text("消せるものを集計しています").foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(easy > 0 ? "\(ByteFormat.string(easy)) をすぐに空けられます"
                                 : "すぐ消せる大きなものはありません")
                                .font(.title.bold())
                                .contentTransition(.numericText())
                        }
                    }
                    if let look { CapacityLegend(look: look, ready: ready) }
                    ChangeLine()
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
                    IconTile(symbol: "trash", color: .secondary)
                    Text("ゴミ箱に \(ByteFormat.string(size))").bold().contentTransition(.numericText())
                    Spacer()
                    Button("中を見る") { NSWorkspace.shared.open(URL(fileURLWithPath: TrashBin().path)) }
                    Button("空にする…") { model.confirmsEmptying = true }.disabled(model.isBusy)
                        .animation(soft(0.25), value: model.isBusy)
                }
            }
            .transition(.opacity)
        }
    }

    private var anomalies: some View {
        Card {
            Text("気になる増え方").bold()
            ForEach(model.report.anomalies) { anomaly in
                Divider()
                AnomalyRow(anomaly: anomaly)
            }
        }
    }
}

/// 前に比べてどれだけ変わり、何が増やしたか。押すと「増加」を開く
private struct ChangeLine: View {
    @Environment(AppModel.self) private var model

    private func text(_ note: ChangeNote) -> String {
        "この\(spanText(note.interval))で \(note.change >= 0 ? "+" : "−")\(ByteFormat.string(abs(note.change)))"
            + (note.cause.map { "。主に \($0)(+\(ByteFormat.string(note.amount)))" } ?? "")
    }

    var body: some View {
        if let note = model.changeNote {
            Button { model.section = .growth } label: {
                HStack(spacing: 6) {
                    Image(systemName: note.change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .foregroundStyle(MarketColor.line(note.change))
                        .contentTransition(.symbolEffect(.replace))
                    Text(text(note)).lineLimit(1).truncationMode(.middle).contentTransition(.numericText())
                    Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                }
                .font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("このアプリで消した分は、減った量に数えません")
            .transition(.opacity)
        }
    }
}

/// 候補のまとまり。行を開くと、中の場所を1つずつ選べる
private struct CandidateGroup: View {
    @Environment(AppModel.self) private var model
    @State private var opened = Set<String>()
    @State private var full = Set<String>()
    let title: String
    let group: Candidate.Group

    /// 開いた時に最初に見せる数
    private static let short = 12
    private static let generic: Set<String> = ["node_modules", "target", ".build", "build", ".cxx", ".venv"]

    var body: some View {
        let list = (model.candidates ?? []).filter { $0.group == group }
        if !list.isEmpty {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).bold()
                    Spacer()
                    Text(ByteFormat.string(list.reduce(0) { $0 + $1.size })).bold().monospacedDigit()
                        .contentTransition(.numericText())
                }
                ForEach(list) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        Divider()
                        row(candidate)
                        if opened.contains(candidate.id) { places(candidate) }
                    }
                    .transition(.row)
                }
            }
            .transition(.opacity)
        }
    }

    private func toggleOpen(_ candidate: Candidate) {
        withAnimation(.snappy(duration: 0.2)) {
            if opened.remove(candidate.id) == nil { opened.insert(candidate.id) }
        }
    }

    private func row(_ candidate: Candidate) -> some View {
        let paths = candidate.paths, count = paths.count { model.picked.contains($0) }
        return HStack(spacing: 12) {
            Button {
                // 一部だけ選んでいる時は、まず全部を選ぶ
                if count == paths.count { model.picked.subtract(paths) } else { model.picked.formUnion(paths) }
            } label: {
                CheckMark(on: count > 0, partial: count < paths.count).padding(4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(candidate.title)を選ぶ")
            .accessibilityAddTraits(count > 0 ? .isSelected : [])
            Button { paths.count > 1 ? toggleOpen(candidate) : model.reveal(path: paths[0]) } label: {
                HStack(spacing: 10) {
                    IconTile(symbol: symbol(candidate), color: Palette.safety(candidate.level))
                    VStack(alignment: .leading) {
                        // 1か所だけなら、何のものか分かる名前にする
                        Text(paths.count == 1 && Self.generic.contains(candidate.title) ? name(paths[0]) : candidate.title)
                        Text(caption(candidate, chosen: count))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(ByteFormat.string(candidate.size)).bold().monospacedDigit().contentTransition(.numericText())
                        .frame(width: 80, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(opened.contains(candidate.id) ? 90 : 0))
                        .frame(width: 14)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(paths.count > 1 ? "中の場所を見て選ぶ" : model.verdict(paths[0]).reason)
        }
        .contextMenu { ItemMenu(paths: paths) }
    }

    private func places(_ candidate: Candidate) -> some View {
        let all = full.contains(candidate.id)
        return VStack(spacing: 0) {
            ForEach(all ? candidate.places : Array(candidate.places.prefix(Self.short))) { place in
                let on = model.picked.contains(place.path)
                HStack(spacing: 10) {
                    Button { if model.picked.remove(place.path) == nil { model.picked.insert(place.path) } } label: {
                        HStack(spacing: 10) {
                            CheckMark(on: on, size: 15)
                            Text(name(place.path)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            Text(ByteFormat.string(place.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    Button("場所を見る", systemImage: "arrow.right.circle") { model.reveal(path: place.path) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                .font(.callout)
                .padding(.vertical, 5)
                .help(Paths.short(place.path))
                .contextMenu { ItemMenu(paths: [place.path]) }
                .transition(.row)
            }
            if !all, candidate.places.count > Self.short {
                Button("ほか\(candidate.places.count - Self.short)か所を表示") {
                    withAnimation(.smooth) { _ = full.insert(candidate.id) }
                }
                .padding(.top, 6)
            }
        }
        .padding(.leading, 42)
        .transition(.opacity)
    }

    /// 見出しで分かることは繰り返さない
    private func caption(_ candidate: Candidate, chosen: Int) -> String {
        let places = "\(chosen) / \(candidate.places.count)か所"
        if candidate.group == .active { return candidate.places.count > 1 ? places : Paths.short(candidate.paths[0]) }
        return Paths.short(candidate.detail) + (candidate.places.count > 1 ? "・" + places : "")
    }

    /// 「node_modules」だけでは何のものか分からないので、プロジェクトの名前を使う
    private func name(_ path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return Self.generic.contains(last) ? "\(parent) / \(last)" : last
    }

    private func symbol(_ candidate: Candidate) -> String {
        let path = candidate.paths.first ?? ""
        switch candidate.id {
        case "logs": return "doc.text"
        case "downloads": return "arrow.down.circle"
        case "caches": return "internaldrive"
        default: break
        }
        if path.contains("CoreSimulator") || path.hasSuffix("/avd") { return "iphone" }
        if path.contains("/Xcode/") { return "hammer" }
        if GrowthCategory.of(path, rules: model.rules) == .model { return "brain" }
        return "shippingbox"
    }
}

struct AnomalyRow: View {
    @Environment(AppModel.self) private var model
    let anomaly: Anomaly

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            VStack(alignment: .leading) {
                Text("\(anomaly.kind.rawValue): \(Paths.display(anomaly.path))").lineLimit(1).truncationMode(.middle)
                Text(anomaly.evidence).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("表示") { model.reveal(path: anomaly.path) }
        }
    }
}
