import AppKit
import DiskmngCore
import SwiftUI

// 一覧の共通部品。OS 標準の表を使わず、概要のカードと同じ見た目に揃える

/// 内容をひとまとまりにする、角の丸い地
struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color.white.opacity(0.06) : .white, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
    }
}

/// 一覧の先頭に置く記号。台紙を敷かず、色だけを付ける
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.62))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 選べる行を縦に並べる。クリック、⌘ と ⇧ を使った選択、矢印キーに対応する
struct CardList<Element: Identifiable, Row: View>: View where Element.ID == String {
    enum Style {
        /// 行のどこを押しても印が付く。まとめて消すものを選ぶ一覧に使う
        case check
        /// 1つを選び、⌘ と ⇧ で増やす。選んだものの詳細を別に出す一覧に使う
        case select
    }

    @FocusState private var focused: Bool
    @State private var cursor: String?
    let items: [Element]
    @Binding var selection: Set<String>
    var style = Style.check
    var spacing: CGFloat = 6
    var section = Section.files
    /// ダブルクリックと return
    var open: ((Element) -> Void)?
    /// スペースキー
    var preview: ((Element) -> Void)?
    /// ← と →。処理した場合は true
    var fold: ((Element, Bool) -> Bool)?
    var paths: (Element) -> [String]
    @ViewBuilder let row: (Element) -> Row

    private func click(_ element: Element) {
        focused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let from = items.firstIndex(where: { $0.id == cursor }),
           let to = items.firstIndex(where: { $0.id == element.id }) {
            selection.formUnion(items[min(from, to)...max(from, to)].map(\.id))
            return
        }
        cursor = element.id
        if style == .check || flags.contains(.command) { toggle(element.id) } else { selection = [element.id] }
    }

    private func toggle(_ id: String) {
        if selection.remove(id) == nil { selection.insert(id) }
    }

    private func move(_ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let now = items.firstIndex { $0.id == (cursor ?? selection.first) }
        let index = now.map { min(items.count - 1, max(0, $0 + step)) } ?? 0
        cursor = items[index].id
        if style == .select { selection = [items[index].id] }
        proxy.scrollTo(items[index].id)
        return .handled
    }

    private func onCursor(_ action: (Element) -> Bool) -> KeyPress.Result {
        guard let element = items.first(where: { $0.id == (cursor ?? selection.first) }) else { return .ignored }
        return action(element) ? .handled : .ignored
    }

    /// 選んだ行の上なら、選んだもの全部を対象にする
    private func targets(_ element: Element) -> [String] {
        selection.contains(element.id) ? items.filter { selection.contains($0.id) }.flatMap(paths) : paths(element)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: spacing) {
                    ForEach(items) { element in
                        let selected = selection.contains(element.id)
                        RowSurface(selected: selected, focused: focused && cursor == element.id, card: style == .check) {
                            HStack(spacing: 12) {
                                if style == .check { CheckMark(on: selected) }
                                row(element)
                            }
                        }
                        .onTapGesture { click(element) }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { open?(element) })
                        .contextMenu { ItemMenu(paths: targets(element)) }
                        .transition(.row)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { click(element) }
                    }
                }
                .padding(.horizontal, 16)
                BarSpace(section: section)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1, proxy) }
            .onKeyPress(.downArrow) { move(1, proxy) }
            .onKeyPress(.leftArrow) { onCursor { fold?($0, false) ?? false } }
            .onKeyPress(.rightArrow) { onCursor { fold?($0, true) ?? false } }
            .onKeyPress(.space) { onCursor { preview?($0); return preview != nil } }
            .onKeyPress(.return) {
                onCursor { element in
                    if style == .check { toggle(element.id) } else { open?(element) }
                    return true
                }
            }
        }
    }
}

/// 行の地。マウスを重ねると浮き、選ぶと強調色になる
struct RowSurface<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    var selected = false
    var focused = false
    /// 1行ずつカードにするか、地を出さずに詰めて並べるか
    var card = true
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: card ? 12 : 8, style: .continuous)
        content
            .padding(.horizontal, card ? 14 : 10)
            .padding(.vertical, card ? 10 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if card { shape.fill(scheme == .dark ? Color.white.opacity(0.06) : .white) }
                if selected { shape.fill(.tint.opacity(0.16)) } else if hovering { shape.fill(.primary.opacity(0.05)) }
            }
            .overlay {
                if selected || focused {
                    shape.strokeBorder(.tint.opacity(selected ? 0.7 : 0.4), lineWidth: 1.5)
                } else if card {
                    shape.strokeBorder(.primary.opacity(0.07))
                }
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.snappy(duration: 0.2), value: selected)
    }
}

/// 丸いチェックの印
struct CheckMark: View {
    let on: Bool
    /// 中の一部だけを選んでいる
    var partial = false
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: !on ? "circle" : partial ? "minus.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: size))
            .symbolRenderingMode(.palette)
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary), .tint)
            .contentTransition(.symbolEffect(.replace))
    }
}

struct RoundCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                CheckMark(on: configuration.isOn)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// 横に並んだ選択肢から1つを選ぶ
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = selection == option.value
                Button { withAnimation(.snappy(duration: 0.2)) { selection = option.value } } label: {
                    Text(option.title)
                        .fontWeight(on ? .semibold : .regular)
                        .foregroundStyle(on ? .primary : .secondary)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(on ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.primary.opacity(0.05), in: Capsule())
        .fixedSize()
    }
}

/// 押すと絞り込みが効く印
struct FilterChip: View {
    let title: String
    var detail: String?
    var color: Color?
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title)
                if let detail { Text(detail).foregroundStyle(.secondary).monospacedDigit() }
            }
            .font(.callout)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background { Capsule().fill(on ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(0.05))) }
            .overlay { Capsule().strokeBorder(.tint.opacity(on ? 0.7 : 0), lineWidth: 1.5) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 画面の中で使うボタン。角を丸めた帯で、主な操作だけを強調色にする
struct PillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(prominent ? .semibold : .medium)
            .foregroundStyle(prominent ? AnyShapeStyle(.white)
                             : configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .padding(.horizontal, size == .large ? 18 : 14)
            .padding(.vertical, size == .large ? 8 : 6)
            .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.09)), in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button("消す", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.primary.opacity(0.06), in: Capsule())
    }
}

/// 一番大きいものと比べた長さの帯
struct SizeBar: View {
    let share: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.07))
            Capsule().fill(color.gradient).frame(width: max(5, geometry.size.width * min(1, share)))
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// 読み込み中や空の時の表示
struct EmptyNote: View {
    let symbol: String
    let title: String
    var note: String?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.tint)
            Text(title).font(.title3.bold())
            if let note { Text(note).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
