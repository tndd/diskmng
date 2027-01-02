import SwiftUI

/// 横送りを step ごとの境目で止める。nil なら止めない
private struct StepSnap: ScrollTargetBehavior {
    let step: CGFloat?

    static func nearest(_ x: CGFloat, step: CGFloat, end: CGFloat) -> CGFloat {
        // 端まで送ろうとした時は、端数を残さない
        x >= end - 1 ? max(0, end) : min(end, max(0, (x / step).rounded() * step))
    }

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard let step else { return }
        target.rect.origin.x = Self.nearest(target.rect.minX, step: step,
                                            end: max(0, context.contentSize.width - context.containerSize.width))
    }
}

/// 細いスクロールバー。OS のものは「常に表示」の設定だと太く残るので隠し、
/// マウスを乗せている間とスクロール中だけ、現在の位置を線で示す。つかんで動かせる。
/// 中身のクリックを奪わないように、線は枠のすぐ外(右か下)に置く。使う側で 12pt 以上の余白を空けておく
private struct ThinScroller: ViewModifier {
    private struct Range: Equatable {
        var offset: CGFloat
        var visible: CGFloat
        var content: CGFloat

        var overflow: CGFloat { max(0, content - visible) }
        var length: CGFloat { max(24, visible * visible / max(1, content)) }
        /// 線が動ける長さ
        var track: CGFloat { max(1, visible - length) }
        var travel: CGFloat { overflow > 0 ? min(1, max(0, offset / overflow)) * track : 0 }
    }

    /// つかめる幅。線は細いまま、押しやすくする
    private static let grip: CGFloat = 12

    let axis: Axis
    @Binding var position: ScrollPosition
    /// 横送りを止める間隔
    let step: CGFloat?
    @State private var range = Range(offset: 0, visible: 0, content: 0)
    @State private var hovering = false
    @State private var scrolling = false
    /// 線の上にポインタがあるか
    @State private var near = false
    /// つかんだ時の線の位置
    @State private var grabbed: CGFloat?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .scrollIndicators(.never)
            // つかんでいる間はポインタに付いていき、離した時に境目へ寄せる
            .scrollTargetBehavior(StepSnap(step: grabbed == nil ? step : nil))
            .onScrollGeometryChange(for: Range.self) { geometry in
                axis == .vertical
                    ? Range(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                            visible: geometry.containerSize.height, content: geometry.contentSize.height)
                    : Range(offset: geometry.contentOffset.x + geometry.contentInsets.leading,
                            visible: geometry.containerSize.width, content: geometry.contentSize.width)
            } action: { _, new in range = new }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .onHover { hovering = $0 }
            .overlay(alignment: axis == .vertical ? .topTrailing : .bottomLeading) { bar }
    }

    @ViewBuilder private var bar: some View {
        if range.overflow > 1 {
            let vertical = axis == .vertical, shown = hovering || near || scrolling || grabbed != nil
            let wide = near || grabbed != nil, thickness: CGFloat = wide ? 6 : 3
            // 全体を透明にするとつかめなくなるので、色だけを消す
            Capsule().fill(.primary.opacity(!shown ? 0 : wide ? 0.45 : 0.25))
                .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
                .frame(width: vertical ? Self.grip : range.length, height: vertical ? range.length : Self.grip,
                       alignment: vertical ? .leading : .top)
                .contentShape(Rectangle())
                .onHover { near = $0 }
                .gesture(drag)
                .offset(x: vertical ? Self.grip : range.travel, y: vertical ? range.travel : Self.grip)
                .animation(.easeOut(duration: 0.2), value: shown)
                .animation(.easeOut(duration: 0.12), value: wide)
                .accessibilityHidden(true)
        }
    }

    /// 線は動かすと一緒に動くので、画面全体を基準に測る
    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = grabbed ?? range.travel
                grabbed = start
                let target = target(value, from: start)
                if axis == .vertical { position.scrollTo(y: target) } else { position.scrollTo(x: target) }
            }
            .onEnded { value in
                let start = grabbed ?? range.travel
                grabbed = nil
                guard let step, axis == .horizontal else { return }
                let x = StepSnap.nearest(target(value, from: start), step: step, end: range.overflow)
                withAnimation(soft()) { position.scrollTo(x: x) }
            }
    }

    /// start にあった線をポインタの分だけ動かした時の、中身の位置
    private func target(_ value: DragGesture.Value, from start: CGFloat) -> CGFloat {
        let moved = axis == .vertical ? value.translation.height : value.translation.width
        return min(1, max(0, (start + moved) / range.track)) * range.overflow
    }
}

/// 位置を外から決めない時のための入れ物
private struct OwnScroller: ViewModifier {
    let axis: Axis
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content.modifier(ThinScroller(axis: axis, position: $position, step: nil))
    }
}

extension View {
    func thinScroller(_ axis: Axis) -> some View { modifier(OwnScroller(axis: axis)) }

    /// step を渡すと、横送りをその間隔の境目で止める
    func thinScroller(_ axis: Axis, position: Binding<ScrollPosition>, step: CGFloat? = nil) -> some View {
        modifier(ThinScroller(axis: axis, position: position, step: step))
    }
}
