import Charts
import DiskmngCore
import SwiftUI

/// 「増加」の画面で比べる期間。どの図も同じ期間にする
enum GrowthSpan: String, CaseIterable {
    case week = "7日", month = "30日", all = "すべて"
    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .all: nil
        }
    }
}

/// 「増加」の画面に出すもの
struct GrowthData: Sendable {
    var days: [UsageDay] = []
    var holdings: [Holding] = []
    /// 比べた時点と、そこからの長さ。比べられる記録がなければ nil
    var since: Date?
    var interval: TimeInterval?
    /// 増えた場所。比べられる記録がなければ、直近7日に作られたファイルからの推定
    var places: [GrowthPlace] = []
}

struct GrowthView: View {
    private struct Key: Equatable {
        var tree: ObjectIdentifier?
        var span: GrowthSpan
        var visible: Bool
    }

    @Environment(AppModel.self) private var model
    @Environment(\.isScreenVisible) private var visible
    @State private var span = GrowthSpan.week
    @State private var data: GrowthData?
    /// 今の data を集めた時の条件
    @State private var loaded: Key?
    @State private var writers: [Writer]?
    @State private var sampling = false

    private var key: Key { Key(tree: model.tree.map(ObjectIdentifier.init), span: span, visible: visible) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    PillPicker(selection: $span, options: GrowthSpan.allCases.map { ($0, $0.rawValue) })
                    if let since = data?.since {
                        Text("\(since.formatted(date: .numeric, time: .shortened)) の記録と比べています")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    // 期間を変えた時は、前の図を見せたまま集め直す
                    if data != nil, visible, loaded != key { Orbit().transition(.opacity) }
                    Spacer()
                }
                if let data {
                    GrowthBreakdown(places: data.places, note: data.interval.map { "この\(spanText($0))で増えた分" }
                                    ?? "直近7日に作られたファイルからの推定です").rises(0)
                    UsageChart(days: data.days).rises(1)
                    HoldingsBoard(holdings: data.holdings, since: data.since).rises(2)
                    processes.rises(3)
                } else {
                    Waiting(title: "増えた場所を調べています").frame(minHeight: 320)
                }
            }
            .frame(maxWidth: 820)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .task(id: key) {
            // 見えていない間は集めず、次に開いた時に集める
            guard visible, loaded != key else { return }
            let key = key
            let found = await model.growth(span)
            guard !Task.isCancelled else { return }
            withAnimation(data == nil ? nil : soft(0.45)) {
                data = found
                loaded = key
            }
        }
    }

    private var processes: some View {
        Card {
            HStack {
                IconTile(symbol: "pencil.line", color: model.theme.accent)
                VStack(alignment: .leading) {
                    Text("今書き込んでいるプロセス").font(.headline)
                    Text("参考の値です。増加量とは一致せず、権限のないプロセスは含みません")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if sampling { Orbit() }
                Button(sampling ? "調べています…" : "3秒間調べる") {
                    sampling = true
                    Task {
                        let found = await Writers.sample()
                        withAnimation(soft()) {
                            writers = found
                            sampling = false
                        }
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

/// 1日ごとの使用量の傾向。マウスを重ねると、その日の値を出す
struct UsageChart: View {
    @Environment(AppModel.self) private var model
    @State private var pointed: Date?
    let days: [UsageDay]

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let first = days.first, let last = days.last, days.count > 1 {
                    let change = last.used - first.used, length = last.id - first.id
                    if first.estimated {
                        // 消した分が分からないので、増えた量としては言い切らない
                        VStack(alignment: .leading, spacing: 2) {
                            Text("この\(length)日間に作られたもの \(ByteFormat.string(max(0, change)))")
                                .font(.title2.bold()).monospacedDigit().contentTransition(.numericText())
                            Text("今残っているファイルの合計です。途中で消した分は含みません").foregroundStyle(.secondary)
                        }
                    } else {
                        let pace = change / Int64(length), sign = change >= 0 ? "+" : "−"
                        Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.title2.bold()).foregroundStyle(change >= 0 ? .orange : .green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("1日あたり \(sign)\(ByteFormat.string(abs(pace)))")
                                .font(.title2.bold()).monospacedDigit().contentTransition(.numericText())
                            Text("この\(length)日間で \(sign)\(ByteFormat.string(abs(change)))").foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("使用量の傾向").font(.title2.bold())
                }
                Spacer()
            }
            if days.count > 1 {
                chart(days).frame(height: 210).padding(.top, 8)
                if days.contains(where: \.estimated) {
                    HStack(spacing: 6) {
                        Line().stroke(model.theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                            .frame(width: 22, height: 2)
                        Text("点線は推定です。実際の増え方は、これよりゆるやかです。測った日が増えるほど、実線に替わっていきます。")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 10) {
                    Text("傾向を出すには、もう一度だけ全体のスキャンが必要です。\n今あるファイルの作成日から、過去30日の動きを推定します。")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("全体をスキャン") {
                        model.section = .overview
                        model.refresh(forceFull: true)
                    }
                    .buttonStyle(PillStyle(prominent: true))
                    .disabled(model.isBusy)
                }
                .frame(maxWidth: .infinity, minHeight: 130)
            }
        }
    }

    private func chart(_ days: [UsageDay]) -> some View {
        let values = days.map { Double($0.used) / 1e9 }
        let low = values.min()!, high = values.max()!, room = max(1, (high - low) * 0.2)
        let near = pointed.flatMap { date in
            days.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        return Chart {
            ForEach(days.indices, id: \.self) { index in
                AreaMark(x: .value("日", days[index].date), yStart: .value("下端", low - room),
                         yEnd: .value("使用量", values[index]))
                    .foregroundStyle(LinearGradient(colors: [model.theme.accent.opacity(0.26), model.theme.accent.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            ForEach(days.indices.dropFirst(), id: \.self) { index in
                // 推定と、測っていない日をまたぐ所は点線にする
                let solid = !days[index - 1].estimated && days[index].id - days[index - 1].id == 1
                ForEach([index - 1, index], id: \.self) { end in
                    LineMark(x: .value("日", days[end].date), y: .value("使用量", values[end]),
                             series: .value("区間", index))
                }
                .foregroundStyle(model.theme.accent.opacity(solid ? 1 : 0.6))
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: solid ? [] : [1, 5]))
            }
            if let day = near ?? days.last {
                if near != nil { RuleMark(x: .value("日", day.date)).foregroundStyle(.secondary.opacity(0.4)) }
                PointMark(x: .value("日", day.date), y: .value("使用量", Double(day.used) / 1e9))
                    .symbolSize(80)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(spacing: 1) {
                            Text((day.estimated ? "約 " : "") + ByteFormat.string(day.used)).font(.callout.bold())
                                .monospacedDigit()
                            if near != nil {
                                Text(day.date.formatted(.dateTime.month().day().weekday()))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
            }
        }
        .foregroundStyle(model.theme.accent)
        // 変化が読めるように、0 からではなく値の範囲に合わせる。線の下の淡い色は飾りで、量は表さない
        .chartYScale(domain: (low - room)...(high + room * 1.6))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let number = value.as(Double.self) { Text("\(Int(number)) GB") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
            }
        }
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

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

extension GrowthCategory {
    var symbol: String {
        switch self {
        case .emulator: "iphone"
        case .build: "hammer"
        case .model: "brain"
        case .cache: "internaldrive"
        case .app: "app"
        case .personal: "person"
        case .other: "ellipsis"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .build: theme.mark(0)
        case .cache: theme.mark(1)
        case .model: theme.mark(2)
        case .emulator: theme.mark(3)
        case .app: theme.mark(4)
        case .personal: theme.mark(5)
        case .other: .gray
        }
    }
}

/// 何が増やしたか。種類ごとの割合を1本の帯で見せ、押すとその場所だけに絞る
struct GrowthBreakdown: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picked: GrowthCategory?
    @State private var all = false
    /// 帯と棒が伸びる度合い
    @State private var grown = 0.0
    let places: [GrowthPlace]
    let note: String

    private static let short = 8

    var body: some View {
        let total = places.reduce(0) { $0 + $1.amount }
        let kinds = GrowthCategory.allCases.map { kind in
            (kind: kind, amount: places.filter { $0.category == kind }.reduce(0) { $0 + $1.amount })
        }.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }
        Card {
            if let first = kinds.first {
                VStack(alignment: .leading, spacing: 2) {
                    Text("いちばん増えたのは、\(first.kind.rawValue)").font(.title2.bold())
                    Text("\(note)。全体で +\(ByteFormat.string(total))").foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
                bar(kinds, total: total)
                legend(kinds, total: total).padding(.vertical, 8)
                rows(largest: places.first?.amount ?? 1)
            } else {
                Text("大きく増えた場所はありません").font(.title2.bold())
                Text(note).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            // 帯が伸びる動きは、前に見た時から増え方が変わった時だけ
            let moved = model.growthMoved(GrowthCategory.allCases.map { kind in
                places.filter { $0.category == kind }.reduce(0) { $0 + $1.amount }
            })
            withAnimation(reduceMotion || !moved ? nil : .smooth(duration: 0.8)) { grown = 1 }
        }
    }

    private func toggle(_ kind: GrowthCategory) {
        withAnimation(.smooth(duration: 0.3)) { picked = picked == kind ? nil : kind }
    }

    private func bar(_ kinds: [(kind: GrowthCategory, amount: Int64)], total: Int64) -> some View {
        GeometryReader { geometry in
            let room = geometry.size.width - CGFloat(kinds.count - 1) * 3
            HStack(spacing: 3) {
                ForEach(kinds, id: \.kind) { item in
                    item.kind.color(model.theme)
                        .opacity(picked == nil || picked == item.kind ? 1 : 0.22)
                        .frame(width: max(4, room * Double(item.amount) / Double(max(1, total)) * grown))
                        .onTapGesture { toggle(item.kind) }
                }
            }
        }
        .frame(height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }

    private func legend(_ kinds: [(kind: GrowthCategory, amount: Int64)], total: Int64) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)], alignment: .leading,
                  spacing: 8) {
            ForEach(kinds, id: \.kind) { item in
                let on = picked == item.kind, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button { toggle(item.kind) } label: {
                    HStack(spacing: 10) {
                        IconTile(symbol: item.kind.symbol, color: item.kind.color(model.theme), size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.kind.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text("+" + ByteFormat.string(item.amount)).fontWeight(.semibold)
                                Text((Double(item.amount) / Double(max(1, total))).formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(.primary.opacity(on ? 0.1 : 0.04), in: shape)
                    .overlay { shape.strokeBorder(.tint.opacity(on ? 0.7 : 0), lineWidth: 1.5) }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func rows(largest: Int64) -> some View {
        let list = picked == nil ? places : places.filter { $0.category == picked }
        let shown = all ? list : Array(list.prefix(Self.short))
        VStack(spacing: 2) {
            ForEach(shown) { place in
                RowSurface(card: false) { row(place, largest: largest) }
                    .onTapGesture { model.reveal(path: place.paths[0]) }
                    .contextMenu { ItemMenu(paths: place.paths) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.reveal(path: place.paths[0]) }
                    .transition(.opacity)
            }
        }
        if list.count > Self.short {
            Button(all ? "少なく表示" : "ほか\(list.count - Self.short)件を表示") { withAnimation(.smooth) { all.toggle() } }
                .frame(maxWidth: .infinity)
        }
    }

    private func row(_ place: GrowthPlace, largest: Int64) -> some View {
        let color = place.category.color(model.theme)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(place.paths.count > 1 ? "\(place.paths.count)か所" : Paths.short(place.paths[0]))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color)
                    .frame(width: max(4, geometry.size.width * Double(place.amount) / Double(max(1, largest)) * grown))
            }
            .frame(height: 12)
            .frame(maxWidth: 260)
            Text("+" + ByteFormat.string(place.amount)).fontWeight(.semibold).monospacedDigit()
                .frame(width: 84, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .help(place.paths.map { Paths.short($0) }.joined(separator: "\n"))
    }
}
