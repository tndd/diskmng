import DiskmngCore
import SwiftUI

/// 走査の間、見つけた量に合わせて円が組み上がっていく画面
struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let progress = model.progress
        VStack(spacing: 24) {
            BuildingDisk(progress: progress, expected: model.expectedSize, accent: model.theme.accent,
                         color: { color(ScanBuild.path($0, progress?.buckets ?? [], root: model.root ?? "/")) })
                .frame(maxWidth: 440, maxHeight: 440)
                .aspectRatio(1, contentMode: .fit)
            VStack(spacing: 6) {
                Text("\((progress?.files ?? 0).formatted()) ファイルを調べました")
                    .font(.title3.bold()).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: progress?.files)
                Text(progress?.folder.map { Paths.short($0) } ?? "準備しています")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 520)
            }
            biggest(progress)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func color(_ path: String) -> Color {
        Palette.branch(model.colors.provisional(path), theme: model.theme, depth: 0).color
    }

    /// 見つかった中で大きいフォルダ。順位が入れ替わりながら育つ
    private func biggest(_ progress: ScanProgress?) -> some View {
        let buckets = progress?.buckets ?? []
        let totals = ScanBuild.totals(buckets.map { Double($0.size) }, buckets)
        // 「Users」のような入れ物ではなく、一番細かい階層を挙げる
        let top = buckets.indices.filter { buckets[$0].depth == 2 && totals[$0] > 1e8 }
            .sorted { totals[$0] > totals[$1] }.prefix(4)
        return HStack(spacing: 10) {
            ForEach(Array(top), id: \.self) { index in
                HStack(spacing: 7) {
                    Circle().fill(color(ScanBuild.path(index, buckets, root: model.root ?? "/"))).frame(width: 9, height: 9)
                    Text(buckets[index].name).lineLimit(1).truncationMode(.middle)
                    Text(ByteFormat.string(Int64(totals[index]))).bold().monospacedDigit()
                        .contentTransition(.numericText())
                }
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.primary.opacity(0.06), in: Capsule())
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(height: 34)
        .animation(.spring(duration: 0.5), value: Array(top))
    }
}

/// 途中経過の内訳から図を作る計算
enum ScanBuild {
    /// 子の分を親に足した合計。親の番号は子より小さいので、後ろから足せばよい
    static func totals(_ own: [Double], _ buckets: [ScanProgress.Bucket]) -> [Double] {
        var result = own
        for index in buckets.indices.reversed() {
            if let parent = buckets[index].parent { result[parent] += result[index] }
        }
        return result
    }

    static func path(_ index: Int, _ buckets: [ScanProgress.Bucket], root: String) -> String {
        let base = buckets[index].parent.map { path($0, buckets, root: root) } ?? root
        return (base as NSString).appendingPathComponent(buckets[index].name)
    }
}

/// 毎フレーム、今の値に少しずつ近づけるための状態
@MainActor private final class BuildState {
    var shown: [Double] = []
    /// 輪が内側から伸びる度合い(0…1)
    var grown: [Double] = []
    /// 一度決めた色。毎フレーム、パスから求め直さない
    var colors: [Int: Color] = [:]
    var size = 0.0
    var last: Date?

    func advance(to date: Date, buckets: [ScanProgress.Bucket], total: Int64, instant: Bool) {
        let passed = last.map { min(0.1, date.timeIntervalSince($0)) } ?? 0
        last = date
        while shown.count < buckets.count {
            shown.append(0)
            grown.append(0)
        }
        let pull = instant ? 1 : 1 - exp(-passed * 5), growth = instant ? 1 : passed * 2.2
        for index in buckets.indices {
            shown[index] += (Double(buckets[index].size) - shown[index]) * pull
        }
        for (index, total) in ScanBuild.totals(shown, buckets).enumerated() where total > 0 {
            grown[index] = min(1, grown[index] + growth)
        }
        size += (Double(total) - size) * pull
    }
}

struct BuildingDisk: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = BuildState()
    let progress: ScanProgress?
    /// 全部でどれくらいになりそうか。分かれば、円の埋まり具合が進み具合になる
    let expected: Int64?
    let accent: Color
    let color: (Int) -> Color

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.5 : 1 / 30)) { timeline in
            Canvas { context, size in
                let buckets = progress?.buckets ?? []
                state.advance(to: timeline.date, buckets: buckets, total: progress?.size ?? 0, instant: reduceMotion)
                draw(context, size: size, buckets: buckets, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("スキャンしています")
        .accessibilityValue(ByteFormat.string(progress?.size ?? 0))
    }

    /// 内側の輪は入れ物なので薄くし、外側の中身を目立たせる
    private func tone(_ index: Int, depth: Int) -> Color {
        let base = state.colors[index] ?? color(index)
        state.colors[index] = base
        return base.opacity([0.35, 0.6, 1][min(depth, 2)])
    }

    private func draw(_ context: GraphicsContext, size: CGSize, buckets: [ScanProgress.Bucket], time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 4
        let hole = radius * 0.4, ring = (radius - hole) / 3
        for level in 0..<3 {
            let middle = hole + ring * (CGFloat(level) + 0.5)
            context.stroke(Path(ellipseIn: CGRect(x: center.x - middle, y: center.y - middle,
                                                  width: middle * 2, height: middle * 2)),
                           with: .color(.primary.opacity(0.05)), lineWidth: ring - 3)
        }

        let totals = ScanBuild.totals(state.shown, buckets)
        let found = buckets.indices.reduce(0) { $0 + (buckets[$1].parent == nil ? totals[$1] : 0) }
        let whole = max(1, found, Double(expected ?? 0))
        // 子は親の範囲の先頭から、見つけた順に並べる。順番を変えないので図が跳ねない
        var next = [Double](repeating: 0, count: buckets.count), top = 0.0
        for index in buckets.indices {
            let share = totals[index] / whole
            var start = top
            if let parent = buckets[index].parent {
                start = next[parent]
                next[parent] += share
            } else {
                top += share
            }
            next[index] = start
            guard share > 0.0015 else { continue }
            let inner = hole + ring * CGFloat(buckets[index].depth) + 1.5
            // 新しい扇形は、少し行き過ぎてから収まる
            let t = state.grown[index], eased = 1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)
            let outer = inner + max(0.5, (ring - 3) * eased)
            let gap = min(share * 0.2, 0.0016)
            var path = Path()
            let from = Angle.degrees((start + gap) * 360 - 90), to = Angle.degrees((start + share - gap) * 360 - 90)
            path.addArc(center: center, radius: outer, startAngle: from, endAngle: to, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: to, endAngle: from, clockwise: true)
            path.closeSubpath()
            context.fill(path, with: .color(tone(index, depth: buckets[index].depth)))
        }

        if !reduceMotion {
            // 動いていることが常に分かるように、縁を光が回る
            var sweep = Path()
            let angle = time.truncatingRemainder(dividingBy: 2.4) / 2.4 * 360
            sweep.addArc(center: center, radius: hole - 7, startAngle: .degrees(angle), endAngle: .degrees(angle + 70),
                         clockwise: false)
            context.stroke(sweep, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        context.draw(Text(ByteFormat.string(Int64(state.size))).font(.system(size: radius * 0.13, weight: .bold))
            .monospacedDigit(), at: CGPoint(x: center.x, y: center.y - radius * 0.03))
        let note = expected.map { "\(Int(min(0.99, state.size / Double(max(1, $0))) * 100))%" } ?? "見つけた量"
        context.draw(Text(note).font(.callout).foregroundStyle(.secondary).monospacedDigit(),
                     at: CGPoint(x: center.x, y: center.y + radius * 0.1))
    }
}

/// 変化した場所だけを調べている間の、画面下の小さな表示
struct ScanPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1 / 30)) { timeline in
                let turn = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 1.6) / 1.6
                ZStack {
                    ForEach(0..<4) { index in
                        Circle().trim(from: 0.02, to: 0.2)
                            .stroke(model.theme.mark(index), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees((Double(index) / 4 + turn) * 360))
                    }
                }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.status).font(.callout.bold())
                Text(model.progress?.folder.map { Paths.short($0) } ?? " ")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let progress = model.progress {
                Text("\(progress.files.formatted()) ファイル").font(.callout).monospacedDigit()
                    .contentTransition(.numericText()).animation(.snappy, value: progress.files)
            }
            Button("中止") { model.cancelScan() }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
    }
}
