import SwiftUI

/// 細いスクロールバー。OS のものは「常に表示」の設定だと太く残るので隠し、
/// マウスを乗せている間とスクロール中だけ、現在の位置を線で示す
private struct ThinScroller: ViewModifier {
    private struct Range: Equatable {
        var offset: CGFloat
        var visible: CGFloat
        var content: CGFloat
    }

    let axis: Axis
    @State private var range = Range(offset: 0, visible: 0, content: 0)
    @State private var hovering = false
    @State private var scrolling = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.never)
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
        if range.content > range.visible + 1 {
            let length = max(24, range.visible * range.visible / range.content)
            let travel = min(1, max(0, range.offset / (range.content - range.visible))) * (range.visible - length)
            Capsule().fill(.primary.opacity(0.25))
                .frame(width: axis == .vertical ? 3 : length, height: axis == .vertical ? length : 3)
                .offset(x: axis == .vertical ? 0 : travel, y: axis == .vertical ? travel : 0)
                .opacity(hovering || scrolling ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: hovering || scrolling)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    func thinScroller(_ axis: Axis) -> some View { modifier(ThinScroller(axis: axis)) }
}
