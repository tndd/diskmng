import DiskmngCore
import SwiftUI

/// 図を右クリックした項目と、押した位置
struct CardAnchor: Equatable {
    var id: String
    var point: CGPoint
}

/// 右クリックした場所の横に出す小さなカード。右クリックだけでは選ばず、選ぶのはカードの中
private struct ItemCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let item: Item
    let close: () -> Void

    var body: some View {
        let level = model.verdict(item.path).level
        let selected = model.selection.contains(item.id)
        // 保護されたものは、選んでも消せない
        let removable = level != .protected
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                IconTile(symbol: item.kind == .folder ? "folder" : FileKind(name: item.name).symbol,
                         color: model.fill(for: item, depth: 0).mark)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(ByteFormat.string(item.size)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            SafetyBadge(level: level)
            Button { act { model.toggleSelection(item.id) } } label: {
                Text(selected ? "外す" : "選択に追加").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillStyle(prominent: !selected))
            .disabled(!selected && !removable)
            .probed("card-select")
            HStack(spacing: 6) {
                Button { act { model.showInFinder([item.path]) } } label: {
                    Text("Finder で表示").frame(maxWidth: .infinity)
                }
                Button { act { model.moveToTrash([item.path]) } } label: {
                    Text("ゴミ箱に入れる").frame(maxWidth: .infinity)
                }
                .disabled(!removable || model.isBusy)
            }
            .buttonStyle(PillStyle())
            .font(.caption)
        }
        .padding(14)
        .frame(width: 236)
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.1)) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.18), radius: 16, y: 6)
        // カードの地を押しても、下の図には届かせない
        .contentShape(shape)
        .onTapGesture {}
    }

    private func act(_ action: () -> Void) {
        action()
        close()
    }
}

/// 図の上にカードを重ねる。図の外へはみ出さない側に出す
private struct ItemCardLayer: ViewModifier {
    @Binding var anchor: CardAnchor?
    let item: Item?
    let folder: String
    let size: CGSize
    let focused: FocusState<Bool>.Binding
    @State private var card = CGSize(width: 236, height: 160)

    private func origin(_ point: CGPoint) -> CGSize {
        func place(_ at: CGFloat, _ length: CGFloat, _ limit: CGFloat) -> CGFloat {
            let after = at + 12 + length <= limit ? at + 12 : at - 12 - length
            return max(0, min(after, limit - length))
        }
        return CGSize(width: place(point.x, card.width, size.width), height: place(point.y, card.height, size.height))
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if let anchor, let item {
                        ItemCard(item: item) {
                            self.anchor = nil
                            focused.wrappedValue = true
                        }
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { card = $0 }
                        .offset(origin(anchor.point))
                        .id(anchor.id)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .animation(soft(0.18), value: anchor)
            }
            .onKeyPress(.escape) {
                guard anchor != nil else { return .ignored }
                anchor = nil
                return .handled
            }
            // 図が変わったら、前の図のカードは残さない
            .onChange(of: folder) { anchor = nil }
            .onChange(of: size) { anchor = nil }
    }
}

extension View {
    func itemCard(_ anchor: Binding<CardAnchor?>, item: Item?, folder: String, size: CGSize,
                  focused: FocusState<Bool>.Binding) -> some View {
        modifier(ItemCardLayer(anchor: anchor, item: item, folder: folder, size: size, focused: focused))
    }
}
