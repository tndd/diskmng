import DiskmngCore
import SwiftUI

/// 各画面の上端の行。ウィンドウのタイトルバーはなく、この行がその代わりになる。
/// 左にはその画面の操作を置き、右端は全体の操作(`HeaderActions`)の分だけ空ける
struct HeaderRow<Content: View>: View {
    static var height: CGFloat { 52 }

    @Environment(\.headerReserve) private var reserve
    let section: Section
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .probed("header:" + section.rawValue)
            .padding(.leading, 16)
            .padding(.trailing, reserve + 10)
            .frame(height: Self.height)
            // 何もない所をつかむと、ウィンドウを動かせる
            .background {
                Color.clear.contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .allowsWindowActivationEvents(true)
            }
    }
}

private struct HeaderReserveKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// 右上に重ねた全体の操作の幅
    var headerReserve: CGFloat {
        get { self[HeaderReserveKey.self] }
        set { self[HeaderReserveKey.self] = newValue }
    }
}

/// どの画面でも右上の同じ位置にある、検索と、調べる場所・再スキャン。
/// 場所の名前が出ても左へ伸びるだけで、右端の丸いボタンは動かない
struct HeaderActions: View {
    @Environment(AppModel.self) private var model
    @Binding var choosingPlace: Bool

    var body: some View {
        HStack(spacing: 8) {
            Divider().frame(height: 18)
            searchButton
            targetCapsule
        }
        .padding(.leading, 2)
        .padding(.trailing, 12)
        .frame(height: HeaderRow<EmptyView>.height)
        .fixedSize()
    }

    private var searchButton: some View {
        Button { model.isSearching = true } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 36)
                .background(.primary.opacity(0.07), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .disabled(model.tree == nil)
        .help("アプリ、ファイル、フォルダを探す(⌘K)")
        .accessibilityLabel("検索")
        .probed("search")
    }

    /// ディスク全体を見ている時は名前を出さない。ほかの場所の時は、全体ではないと分かるように出す
    private var placeName: String? {
        guard let root = model.root else { return "対象を選ぶ" }
        return root == Paths.dataVolume ? nil : Place.name(root)
    }

    private var targetCapsule: some View {
        HStack(spacing: 0) {
            Button { choosingPlace.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: Place.symbol(model.root)).font(.system(size: 14, weight: .medium))
                    if let placeName {
                        Text(placeName).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110).fixedSize()
                    }
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(choosingPlace ? 180 : 0))
                        .animation(soft(0.25), value: choosingPlace)
                }
                .padding(.leading, 13).padding(.trailing, 9)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(model.isBusy)
            .help("調べる場所を選ぶ")
            .accessibilityLabel("調べる場所")
            .probed("place")
            ScanButton().padding(.trailing, 3)
        }
        .background(.primary.opacity(0.07), in: Capsule())
    }
}

/// 右端の青い丸。スキャン中は矢印が回り、乗せると中止の印になる
private struct ScanButton: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    private var help: String {
        if model.isScanning { return "スキャンを中止" }
        guard model.tree != nil, let time = model.lastScan else { return "スキャン" }
        return "前回から変わった場所だけを調べ直します\n最終スキャン " + time.formatted(.relative(presentation: .named))
    }

    private var arrows: some View {
        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 13, weight: .bold))
    }

    var body: some View {
        let dimmed = model.isBusy && !model.isScanning
        Button {
            if model.isScanning { model.cancelScan() } else if model.root == nil { model.chooseFolder() }
            else { model.refresh() }
        } label: {
            ZStack {
                Circle().fill(.tint)
                Group {
                    if model.isScanning && hovering {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                    } else if model.isScanning {
                        Spinning { arrows }
                    } else {
                        // 乗せると少し回って、押せば回り出すことを見せる
                        arrows.rotationEffect(.degrees(hovering ? 60 : 0))
                    }
                }
                .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .brightness(hovering ? 0.08 : 0)
            .opacity(dimmed ? 0.4 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .disabled(dimmed)
        .onHover { hovering = $0 }
        .animation(soft(0.3), value: hovering)
        .help(help)
        .accessibilityLabel(model.isScanning ? "中止" : "スキャン")
    }
}

/// 回り続ける。「視差効果を減らす」の設定では止めたままにする
private struct Spinning<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .rotationEffect(.degrees(turned ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: turned)
            .onAppear { turned = true }
    }
}

/// 押している間だけ少し沈む
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(soft(0.15), value: configuration.isPressed)
    }
}

/// 調べる場所の呼び名と記号
private enum Place {
    static func name(_ root: String) -> String {
        if root == Paths.dataVolume { return "ディスク全体" }
        return root == NSHomeDirectory() ? "ホーム" : (root as NSString).lastPathComponent
    }

    static func symbol(_ root: String?) -> String {
        if root == nil || root == Paths.dataVolume { return "internaldrive" }
        return root == NSHomeDirectory() ? "house" : "folder"
    }
}

/// 右上のカプセルの下に開く、調べる場所の一覧。外を押すか esc で閉じる
struct PlacePanel: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var volume: VolumeInfo?
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: 2) {
                row(Paths.dataVolume)
                row(NSHomeDirectory())
                if let root = model.root, root != Paths.dataVolume, root != NSHomeDirectory() { row(root) }
                Divider().padding(.horizontal, 10).padding(.vertical, 4)
                PlaceRow(symbol: "folder.badge.plus", title: "フォルダを選ぶ…") {
                    close()
                    model.chooseFolder()
                }
                if model.tree != nil, let time = model.lastScan {
                    Text("最終スキャン " + time.formatted(.relative(presentation: .named)))
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
                }
            }
            .padding(6)
            .frame(width: 280)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .padding(.top, HeaderRow<EmptyView>.height - 4).padding(.trailing, 12)
            .probed("places")
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.escape) { close(); return .handled }
        .onAppear {
            focused = true
            volume = VolumeInfo(path: Paths.dataVolume)
        }
    }

    private func row(_ path: String) -> some View {
        let detail: String? = if path == Paths.dataVolume {
            volume.map { "空き \(ByteFormat.string($0.free)) / \(ByteFormat.string($0.total))" }
        } else {
            Paths.display(path)
        }
        // ディスク全体だけ、使っている割合を帯で見せる
        let used = path == Paths.dataVolume ? volume.map { Double($0.used) / Double(max(1, $0.total)) } : nil
        return PlaceRow(symbol: Place.symbol(path), title: Place.name(path), detail: detail, used: used,
                        chosen: model.root == path) {
            close()
            if model.root != path { model.select(root: path) }
        }
        .probed("place:" + path)
    }
}

private struct PlaceRow: View {
    @State private var hovering = false
    let symbol: String
    let title: String
    var detail: String?
    var used: Double?
    var chosen = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15))
                    .foregroundStyle(chosen ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .frame(width: 32, height: 32)
                    .background(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(chosen ? .semibold : .regular)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    if let used {
                        Capsule().fill(.primary.opacity(0.1)).frame(width: 190, height: 4)
                            .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 190 * used) }
                            .padding(.top, 3)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.primary.opacity(hovering ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
