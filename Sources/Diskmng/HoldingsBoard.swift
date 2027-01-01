import DiskmngCore
import SwiftUI

/// 株式のボードのように、大きさと増減を一度に見せる。面積が大きさ、色が増減
struct HoldingsBoard: View {
    enum Order: String, CaseIterable { case size = "大きい順", up = "増えた順", down = "減った順" }

    @Environment(AppModel.self) private var model
    @State private var holdings: [Holding]?
    @State private var since: Date?
    @State private var order = Order.size
    @State private var hovered: String?
    @State private var all = false

    private static let short = 10

    var body: some View {
        let list = holdings ?? []
        Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("銘柄ボード").font(.title2.bold())
                    Text(since.map { "面積が大きさ、色が \($0.formatted(date: .numeric, time: .shortened)) からの増減です" }
                         ?? "スキャンを重ねると、増減の色が付きます").foregroundStyle(.secondary)
                }
                Spacer()
                scale
            }
            if holdings == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 320)
            } else {
                map(list).frame(height: 340).padding(.vertical, 6)
                HStack {
                    PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
                    Spacer()
                }
                table(list)
            }
        }
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            let found = await model.holdings()
            holdings = found.holdings
            since = found.since
        }
    }

    /// 色の読み方
    private var scale: some View {
        HStack(spacing: 6) {
            Text("−10%")
            LinearGradient(colors: [-1, -0.5, 0, 0.5, 1].map { MarketColor.fill($0 * 0.1).color },
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 90, height: 8).clipShape(Capsule())
            Text("+10%")
        }
        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        .accessibilityHidden(true)
    }

    private func map(_ list: [Holding]) -> some View {
        GeometryReader { geometry in
            let rects = Treemap.layout(list.map { Double($0.size) }, in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(list, rects)), id: \.0.id) { holding, rect in
                    if rect.width > 4, rect.height > 4 { tile(holding, rect.insetBy(dx: 1.5, dy: 1.5)) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            // 小さい枠には文字が入らないので、重ねたものの内容を出す
            if let hovered, let item = list.first(where: { $0.id == hovered }) {
                HStack(spacing: 10) {
                    Text(item.title).fontWeight(.semibold).lineLimit(1)
                    Text(Paths.short(item.path)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Text(ByteFormat.string(item.size)).fontWeight(.semibold).monospacedDigit().fixedSize()
                    ChangePill(holding: item)
                }
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(8)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private func tile(_ item: Holding, _ rect: CGRect) -> some View {
        let fill = MarketColor.fill(item.ratio ?? (item.change > 0 ? 1 : 0))
        let shape = RoundedRectangle(cornerRadius: min(8, min(rect.width, rect.height) / 4), style: .continuous)
        // 大きい銘柄ほど文字も大きくする
        let font = min(22, max(9, min(rect.width / 9, rect.height / 5)))
        return Button { model.reveal(path: item.path) } label: {
            ZStack {
                shape.fill(fill.color)
                if rect.width > 36, rect.height > 24 {
                    VStack(spacing: 2) {
                        Text(item.title).font(.system(size: font, weight: .bold)).lineLimit(1).truncationMode(.middle)
                        if rect.height > 48, rect.width > 50 {
                            Text(ByteFormat.string(item.size)).font(.system(size: max(10, font * 0.72))).opacity(0.85)
                                .lineLimit(1)
                        }
                        if rect.height > 62 || rect.height > 38 && rect.width <= 50, item.change != 0 {
                            Text(rect.width > 130 ? item.changeText : item.shortChange)
                                .font(.system(size: max(10, font * 0.72), weight: .semibold)).lineLimit(1)
                        }
                    }
                    .monospacedDigit()
                    .foregroundStyle(fill.ink)
                    .padding(.horizontal, 3)
                }
                if hovered == item.id { shape.strokeBorder(.white.opacity(0.9), lineWidth: 2) }
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .contextMenu { ItemMenu(paths: [item.path]) }
        .accessibilityLabel("\(item.title)、\(ByteFormat.string(item.size))、\(item.changeText)")
        .offset(x: rect.minX, y: rect.minY)
    }

    private func sorted(_ list: [Holding]) -> [Holding] {
        switch order {
        case .size: list
        case .up: list.filter { $0.change > 0 }.sorted { $0.change > $1.change }
        case .down: list.filter { $0.change < 0 }.sorted { $0.change < $1.change }
        }
    }

    @ViewBuilder private func table(_ list: [Holding]) -> some View {
        let list = sorted(list), shown = all ? list : Array(list.prefix(Self.short))
        if list.isEmpty {
            Text("該当するものはありません").foregroundStyle(.secondary).padding(.vertical, 12)
        }
        VStack(spacing: 2) {
            ForEach(shown) { item in
                RowSurface(card: false) { row(item) }
                    .onTapGesture { model.reveal(path: item.path) }
                    .contextMenu { ItemMenu(paths: [item.path]) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.reveal(path: item.path) }
            }
        }
        if list.count > Self.short {
            Button(all ? "少なく表示" : "ほか\(list.count - Self.short)件を表示") { withAnimation(.smooth) { all.toggle() } }
                .frame(maxWidth: .infinity)
        }
    }

    private func row(_ item: Holding) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: item.isFile ? FileKind(name: item.title).symbol : "folder.fill",
                     color: Palette.branch(model.colorIndex(item.path), theme: model.theme, depth: 0).color, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(Paths.short(item.path)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Sparkline(history: item.history, color: MarketColor.line(item.change)).frame(width: 90, height: 26)
            Text(ByteFormat.string(item.size)).fontWeight(.semibold).monospacedDigit().frame(width: 78, alignment: .trailing)
            ChangePill(holding: item).frame(width: 132, alignment: .trailing)
        }
    }
}

extension Holding {
    /// 狭い枠に出す、割合だけの増減
    var shortChange: String {
        guard let ratio else { return "新規" }
        let percent = abs(ratio) * 100
        if percent < 0.1 { return "±0%" }
        return (ratio > 0 ? "+" : "−") + String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }

    var changeText: String {
        if change == 0 { return "±0" }
        let amount = (change > 0 ? "+" : "−") + ByteFormat.string(abs(change))
        guard let ratio else { return amount + " 新規" }
        let percent = abs(ratio) * 100
        return amount + (percent < 0.1 ? "" : " (\(String(format: percent < 10 ? "%.1f" : "%.0f", percent))%)")
    }
}

/// 増減の色。赤が増、青が減。赤と緑にしないのは、色覚によって区別しにくいため
enum MarketColor {
    private static let flat = (0x4A, 0x4E, 0x57), up = (0xD9, 0x3F, 0x3C), down = (0x2F, 0x78, 0xE0)

    /// 10% の増減で一番濃くなる
    static func fill(_ ratio: Double) -> Fill {
        let amount = pow(min(1, abs(ratio) / 0.1), 0.7), to = ratio >= 0 ? up : down
        func mix(_ from: Int, _ to: Int) -> Int { Int(Double(from) + Double(to - from) * amount) }
        return Fill(mix(flat.0, to.0) << 16 | mix(flat.1, to.1) << 8 | mix(flat.2, to.2))
    }

    static func line(_ change: Int64) -> Color {
        change == 0 ? .secondary : Color(hex: change > 0 ? 0xE85A55 : 0x4F93F0)
    }
}

struct ChangePill: View {
    let holding: Holding

    var body: some View {
        let color = MarketColor.line(holding.change)
        Text(holding.changeText)
            .font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
            .foregroundStyle(holding.change == 0 ? .secondary : .primary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(holding.change == 0 ? 0.1 : 0.28), in: Capsule())
            .fixedSize()
    }
}

/// 小さな推移の線。次の記録までは値が変わらないものとして、階段で描く
struct Sparkline: View {
    let history: [(time: Date, size: Int64)]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard let first = history.first, let last = history.last, last.time > first.time else { return }
            // わずかな変化が急な動きに見えないように、縦の幅は大きさの5%より狭くしない
            let sizes = history.map { Double($0.size) }, middle = (sizes.min()! + sizes.max()!) / 2
            let half = max((sizes.max()! - sizes.min()!) / 2, sizes.max()! * 0.025)
            let low = middle - half, high = middle + half
            let span = last.time.timeIntervalSince(first.time)
            func point(_ entry: (time: Date, size: Int64)) -> CGPoint {
                let x = entry.time.timeIntervalSince(first.time) / span * (size.width - 4) + 2
                let y = high > low ? (1 - (Double(entry.size) - low) / (high - low)) * (size.height - 6) + 3 : size.height / 2
                return CGPoint(x: x, y: y)
            }
            var path = Path()
            path.move(to: point(first))
            var previous = point(first)
            for entry in history.dropFirst() {
                let next = point(entry)
                path.addLine(to: CGPoint(x: next.x, y: previous.y))
                path.addLine(to: next)
                previous = next
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: previous.x - 2.5, y: previous.y - 2.5, width: 5, height: 5)),
                         with: .color(color))
        }
        .accessibilityHidden(true)
    }
}
