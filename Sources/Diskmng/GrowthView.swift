import Charts
import DiskmngCore
import SwiftUI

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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                UsageChart()
                bubbles
                if let interval = model.report.interval {
                    list("前回からの増加", "\(String(format: "%.1f", interval / 86_400))日間の平均",
                         empty: "100MB 以上増えた場所はありません。",
                         model.report.items.prefix(30).map {
                             ($0.path, $0.delta, "+\(ByteFormat.string($0.delta))(\(rateText($0.perDay)))")
                         })
                } else {
                    list("直近7日に増えた量(推定)", "比べられる記録がないため、作成日から推定しています",
                         empty: "大きく増えた場所はありません。",
                         estimates.map { ($0.path, $0.recent, "約 \(ByteFormat.string($0.recent))") })
                }
                processes
            }
            .frame(maxWidth: 820)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    /// 増えた場所と量。比べられる記録がなければ推定を使う
    private var grown: [(path: String, amount: Int64)] {
        model.report.interval == nil ? estimates.map { ($0.path, $0.recent) }
            : model.report.items.map { ($0.path, $0.delta) }
    }

    @ViewBuilder private var bubbles: some View {
        let grown = Array(grown.prefix(14))
        if !grown.isEmpty {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text("ふくらんだフォルダ").font(.headline)
                    Text("円の大きさが増えた量です。押すと場所を開きます").font(.caption).foregroundStyle(.secondary)
                }
                BubbleChart(items: grown)
            }
        }
    }

    private func list(_ title: String, _ note: String, empty: String,
                      _ items: [(path: String, amount: Int64, detail: String)]) -> some View {
        let largest = Double(items.map(\.amount).max() ?? 1)
        return Card {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if items.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(items, id: \.path) { item in
                Divider()
                PathRow(path: item.path, title: Paths.label(item.path), detail: item.detail)
                SizeBar(share: Double(item.amount) / largest, color: model.theme.mark(1))
            }
        }
    }

    private var processes: some View {
        Card {
            HStack {
                IconTile(symbol: "pencil.line", color: model.theme.mark(0))
                VStack(alignment: .leading) {
                    Text("今書き込んでいるプロセス").font(.headline)
                    Text("参考の値です。増加量とは一致せず、権限のないプロセスは含みません")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(sampling ? "調べています…" : "3秒間調べる") {
                    sampling = true
                    Task {
                        writers = await Writers.sample()
                        sampling = false
                    }
                }
                .disabled(sampling)
            }
            if let writers {
                if writers.isEmpty { Text("目立った書き込みはありません。").foregroundStyle(.secondary) }
                ForEach(writers) { writer in
                    Divider()
                    HStack {
                        Text(writer.name).fontWeight(.medium)
                        Text("\(writer.pid)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(ByteFormat.string(writer.bytes)).monospacedDigit()
                    }
                }
            }
        }
    }
}

/// 使用量の移り変わり。マウスを重ねると、その時点の値を出す
struct UsageChart: View {
    enum Span: String, CaseIterable {
        case day = "24時間", month = "30日", all = "すべて"
        var length: TimeInterval? {
            switch self {
            case .day: 86_400
            case .month: 30 * 86_400
            case .all: nil
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var history: [(time: Date, used: Int64)] = []
    @State private var span = Span.all
    @State private var pointed: Date?

    private var points: [(time: Date, used: Int64)] {
        guard let length = span.length, let last = history.last else { return history }
        return history.filter { last.time.timeIntervalSince($0.time) <= length }
    }

    var body: some View {
        let points = points
        Card {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let first = points.first, let last = points.last, points.count > 1 {
                    let change = last.used - first.used
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.title2.bold()).foregroundStyle(change >= 0 ? .orange : .green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text((change >= 0 ? "+" : "−") + ByteFormat.string(abs(change)))
                            .font(.title.bold()).monospacedDigit().contentTransition(.numericText())
                        Text("\(first.time.formatted(date: .abbreviated, time: .shortened)) からの使用量の変化")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("使用量の移り変わり").font(.headline)
                }
                Spacer()
                PillPicker(selection: $span, options: Span.allCases.map { ($0, $0.rawValue) })
            }
            if points.count > 1 {
                chart(points).frame(height: 190).padding(.top, 8)
            } else {
                Text("スキャンを重ねると、ここに線が伸びていきます。").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        .task(id: model.lastScan) { withAnimation(.smooth) { history = model.history() } }
    }

    private func chart(_ points: [(time: Date, used: Int64)]) -> some View {
        let values = points.map { Double($0.used) / 1e9 }
        let low = values.min()!, high = values.max()!, room = max(1, (high - low) * 0.25)
        let near = pointed.flatMap { date in
            points.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
        }
        return Chart {
            ForEach(points, id: \.time) { point in
                LineMark(x: .value("時刻", point.time), y: .value("使用量", Double(point.used) / 1e9))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            if let last = near ?? points.last {
                if near != nil {
                    RuleMark(x: .value("時刻", last.time)).foregroundStyle(.secondary.opacity(0.4))
                }
                PointMark(x: .value("時刻", last.time), y: .value("使用量", Double(last.used) / 1e9))
                    .symbolSize(90)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(spacing: 1) {
                            Text(ByteFormat.string(last.used)).font(.callout.bold()).monospacedDigit()
                            if near != nil {
                                Text(last.time.formatted(date: .numeric, time: .shortened))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
            }
        }
        .foregroundStyle(model.theme.accent)
        // 変化が読めるように、0 からではなく値の範囲に合わせる。面では塗らない
        .chartYScale(domain: (low - room)...(high + room * 1.6))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let number = value.as(Double.self) { Text("\(Int(number)) GB") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel() }
        }
        .chartXSelection(value: $pointed)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let point) = phase, let plot = proxy.plotFrame {
                        pointed = proxy.value(atX: point.x - geometry[plot].minX)
                    } else {
                        pointed = nil
                    }
                }
            }
        }
    }
}

/// 増えた量を、ふくらむ泡で見せる
struct BubbleChart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: String?
    @State private var shown = false
    let items: [(path: String, amount: Int64)]

    var body: some View {
        GeometryReader { geometry in
            let circles = Bubbles.layout(items.map { Double($0.amount) }, in: CGRect(origin: .zero, size: geometry.size))
            ForEach(Array(items.enumerated()), id: \.element.path) { index, item in
                bubble(item, size: circles[index].width)
                    .scaleEffect(shown ? (hovered == item.path ? 1.06 : 1) : 0.01)
                    .position(x: circles[index].midX, y: circles[index].midY)
                    .zIndex(hovered == item.path ? 1 : 0)
                    .animation(.spring(duration: 0.3, bounce: 0.5), value: hovered)
                    .animation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.45).delay(Double(index) * 0.05),
                               value: shown)
            }
        }
        .frame(height: 270)
        .onAppear { shown = true }
        // 小さい泡には文字が入らないので、重ねたものを下に書く
        Text(hovered.flatMap { path in items.first { $0.path == path } }
            .map { "\(Paths.short($0.path))  +\(ByteFormat.string($0.amount))" } ?? " ")
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity)
    }

    private func bubble(_ item: (path: String, amount: Int64), size: CGFloat) -> some View {
        let fill = Palette.branch(model.colorIndex(item.path), theme: model.theme, depth: 0)
        return Button { model.reveal(path: item.path) } label: {
            ZStack {
                Circle().fill(fill.color.gradient)
                // 泡らしい照り
                Circle().fill(RadialGradient(colors: [.white.opacity(0.35), .clear], center: .init(x: 0.32, y: 0.26),
                                             startRadius: 0, endRadius: size * 0.42))
                if size > 58 {
                    VStack(spacing: 1) {
                        Text(Paths.label(item.path))
                            .font(.system(size: min(16, size / 8), weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Text("+" + ByteFormat.string(item.amount)).font(.system(size: min(14, size / 9.5))).monospacedDigit()
                    }
                    .foregroundStyle(fill.ink)
                    .padding(.horizontal, size * 0.1)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item.path } else if hovered == item.path { hovered = nil }
        }
        .accessibilityLabel("\(Paths.label(item.path))、\(ByteFormat.string(item.amount)) 増加")
    }
}
