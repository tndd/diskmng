import AppKit
import SwiftUI

// 待ち時間に見せる動き。スキャンの「組み上がる円」と同じ、輪とかけらで揃える

/// 表示が変わる時の動き。「視差効果を減らす」の設定では動かさない
@MainActor func soft(_ duration: Double = 0.35) -> Animation? {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: duration)
}

/// 鉱物の色の弧が回る輪。短い待ち時間に使う
struct Orbit: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isScreenVisible) private var visible
    var size: CGFloat = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !visible)) { timeline in
            let turn = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 1.6) / 1.6
            ZStack {
                ForEach(0..<4) { index in
                    // 弧の長さを互い違いに伸び縮みさせる
                    let breath = 0.13 + 0.07 * sin((turn + Double(index) / 4) * 2 * .pi)
                    Circle().trim(from: 0.02, to: 0.02 + breath)
                        .stroke(model.theme.mark(index), style: StrokeStyle(lineWidth: size * 0.17, lineCap: .round))
                        .rotationEffect(.degrees((Double(index) / 4 + turn) * 360))
                }
            }
            .padding(size * 0.1)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("処理中")
    }
}

/// 画面の真ん中で待つ時の表示。すぐ終わる時にちらつかないよう、少し遅れて出す
struct Waiting: View {
    @State private var shown = false
    let title: String

    var body: some View {
        VStack(spacing: 14) {
            Orbit(size: 46)
            Text(title).font(.callout).foregroundStyle(.secondary)
        }
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown ? 1 : 0.94)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .milliseconds(180))
            withAnimation(soft(0.3)) { shown = true }
        }
    }
}

/// 一覧が届くまで置いておく、中身のない行。上から順に淡い光が通る
struct GhostRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isScreenVisible) private var visible
    var count = 7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !visible)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            VStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { index in
                    let wave = reduceMotion ? 0 : pow(max(0, sin(time * 3.2 - Double(index) * 0.55)), 3)
                    HStack(spacing: 12) {
                        Circle().frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 7) {
                            Capsule().frame(width: 170 + CGFloat(index * 53 % 120), height: 9)
                            Capsule().frame(width: 110 + CGFloat(index * 37 % 90), height: 6)
                        }
                        Spacer()
                        Capsule().frame(width: 64, height: 9)
                    }
                    .foregroundStyle(.primary.opacity(0.07 + 0.07 * wave))
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    // 下の行ほど薄くして、続きがあるように見せる
                    .opacity(1 - Double(index) / Double(count) * 0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement()
        .accessibilityLabel("集めています")
    }
}

/// かけらが中心へ吸い込まれる印。元に戻す時は、中心から外へ出ていく
struct Pieces: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var outward = false
    var size: CGFloat = 34

    private static let count = 9

    private func draw(_ index: Int, _ context: GraphicsContext, _ area: CGSize, _ time: Double) {
        let offset = Double(index) / Double(Self.count)
        let passed = reduceMotion ? offset : (time / 1.5 + offset).truncatingRemainder(dividingBy: 1)
        // 0 が外側、1 が中心
        let depth = outward ? 1 - passed : passed
        let radius = (Double(area.width) / 2 - 3) * (1 - pow(depth, 1.7))
        let angle = Double(index) * 2.4 + depth * 2.6
        let side = 7.5 * (1 - depth * 0.75)
        var piece = context
        piece.translateBy(x: area.width / 2 + cos(angle) * radius, y: area.height / 2 + sin(angle) * radius)
        piece.rotate(by: .radians(angle + depth * 3))
        piece.opacity = min(1, min(depth, 1 - depth) * 6)
        let shape = Path(roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), cornerRadius: side * 0.3)
        piece.fill(shape, with: .color(model.theme.mark(index)))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, area in
                for index in 0..<Self.count { draw(index, context, area, time) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 中身が届いた時に、上のものから順に少し浮き上がって現れる
private struct Rise: ViewModifier {
    @State private var risen = false
    let index: Int

    func body(content: Content) -> some View {
        content
            .opacity(risen ? 1 : 0)
            .offset(y: risen ? 0 : 14)
            .onAppear { withAnimation(soft(0.4)?.delay(Double(index) * 0.06)) { risen = true } }
    }
}

extension View {
    func rises(_ index: Int) -> some View { modifier(Rise(index: index)) }
}

extension AnyTransition {
    /// 一覧の行。消した時は、少し縮んで消える
    static var row: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .scale(scale: 0.94).combined(with: .opacity))
    }
}

/// 図の並びが変わった時に、前の位置から今の位置へ動かすための状態。
/// 大きさの変更では動かさず、key が変わった時だけ動かす
@MainActor final class ShapeMotion<Key: Equatable, Shape> {
    static var duration: Double { 0.32 }

    private var key: Key?
    private var start = Date.distantPast
    private var from: [String: Shape] = [:]
    /// 最後に描いた形
    private(set) var last: [String: Shape] = [:]

    /// 動きの進み具合(0…1)と、動き始めた時の形。key が変わっていたら、今の見た目から動き始める
    func step(_ key: Key, still: Bool) -> (progress: Double, from: [String: Shape]) {
        let date = Date()
        if key != self.key {
            // 初めて出す時は動かさない
            start = self.key == nil || still ? .distantPast : date
            self.key = key
            from = last
        }
        let passed = min(1, max(0, date.timeIntervalSince(start) / Self.duration))
        return (1 - pow(1 - passed, 3), from)
    }

    func drawn(_ shapes: [String: Shape]) { last = shapes }
}
