import AppKit
import SwiftUI

/// 画面を切り替える、左の細い柱。記号の下に短い名前を添える
struct SectionRail: View {
    /// ウィンドウの閉じるボタンなどが収まる幅
    static let width: CGFloat = 80

    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Section.allCases) { RailButton(section: $0) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 38)
        .padding(.bottom, 10)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background { SidebarMaterial().ignoresSafeArea() }
        .overlay(alignment: .trailing) { Divider().ignoresSafeArea() }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        .onChange(of: model.section) { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("画面の切り替え")
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let all = Section.allCases
        guard let now = all.firstIndex(of: model.section), all.indices.contains(now + step) else { return .ignored }
        model.section = all[now + step]
        return .handled
    }
}

/// 標準のサイドバーと同じ、後ろが透ける地
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct RailButton: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    let section: Section

    var body: some View {
        let on = model.section == section
        Button { model.section = section } label: {
            VStack(spacing: 4) {
                SectionGlyph(section: section)
                Text(section.short).font(.system(size: 11, weight: on ? .medium : .regular)).lineLimit(1)
            }
            .foregroundStyle(on ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(.primary.opacity(on ? 0.1 : hovering ? 0.05 : 0),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(section.rawValue)
        .accessibilityLabel(section.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 画面の記号。同じ太さの線で描き、その画面の要点の一か所だけを強調色で塗る
struct SectionGlyph: View {
    let section: Section
    var size: CGFloat = 22

    var body: some View {
        let scale = size / 20
        let style = StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round, lineJoin: .round)
        let fit = CGAffineTransform(scaleX: scale, y: scale)
        let line = line.applying(fit), point = point.applying(fit)
        ZStack {
            line.stroke(style: style)
            point.fill(.tint)
            point.stroke(.tint, style: style)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    // 形はどれも 20 四方の座標で描く

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .continuous)
    }

    /// 線で描く部分
    private var line: Path {
        let center = CGPoint(x: 10, y: 10)
        var path = Path()
        switch section {
        case .overview:
            path.addArc(center: center, radius: 7, startAngle: .degrees(-90), endAngle: .degrees(199), clockwise: false)
        case .disk:
            path.addPath(box(3, 3, 8, 14, 2))
            path.addPath(box(13.5, 3, 3.5, 5, 1.4))
        case .files:
            path.move(to: CGPoint(x: 12, y: 2.5))
            let corners: [(CGFloat, CGFloat)] = [(4.5, 2.5), (4.5, 17.5), (15.5, 17.5), (15.5, 6)]
            for (index, corner) in corners.enumerated() {
                let to = CGPoint(x: corner.0, y: corner.1)
                if index == corners.count - 1 {
                    path.addLine(to: to)
                } else {
                    let next = corners[index + 1]
                    path.addArc(tangent1End: to, tangent2End: CGPoint(x: next.0, y: next.1), radius: 2)
                }
            }
            path.closeSubpath()
        case .apps:
            path.addPath(box(3, 3, 5.5, 5.5, 1.8))
            path.addPath(box(3, 11.5, 5.5, 5.5, 1.8))
            path.addPath(box(11.5, 11.5, 5.5, 5.5, 1.8))
        case .growth:
            path.addPath(box(3, 12, 3, 5, 1.3))
            path.addPath(box(8.5, 8, 3, 9, 1.3))
        case .settings:
            // 上の段の左右の線
            path.move(to: CGPoint(x: 3, y: 6.5))
            path.addLine(to: CGPoint(x: 5.1, y: 6.5))
            path.move(to: CGPoint(x: 9.9, y: 6.5))
            path.addLine(to: CGPoint(x: 17, y: 6.5))
            // 下の段の左右の線と丸
            path.move(to: CGPoint(x: 3, y: 13.5))
            path.addLine(to: CGPoint(x: 10.6, y: 13.5))
            path.move(to: CGPoint(x: 15.4, y: 13.5))
            path.addLine(to: CGPoint(x: 17, y: 13.5))
            path.addEllipse(in: CGRect(x: 10.6, y: 11.1, width: 4.8, height: 4.8))
        }
        return path
    }

    /// 強調色にする部分
    private var point: Path {
        switch section {
        case .overview:
            Path { path in
                path.move(to: CGPoint(x: 10, y: 10))
                path.addArc(center: CGPoint(x: 10, y: 10), radius: 7, startAngle: .degrees(199), endAngle: .degrees(270),
                            clockwise: false)
                path.closeSubpath()
            }
        case .disk: box(13.5, 10.5, 3.5, 6.5, 1.4)
        case .files: box(7.5, 10, 5, 4.5, 1)
        case .apps: Path(ellipseIn: CGRect(x: 11.5, y: 3, width: 5.5, height: 5.5))
        case .growth: box(14, 3, 3, 14, 1.3)
        case .settings: Path(ellipseIn: CGRect(x: 5.1, y: 4.1, width: 4.8, height: 4.8))
        }
    }
}
