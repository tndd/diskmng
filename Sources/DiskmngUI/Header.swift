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

/// どの画面でも右上の同じ位置にある、再スキャンと検索。
/// 場所の名前が出ても左へ伸びるだけで、ボタンは動かない
struct HeaderActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Divider().frame(height: 18)
            scanButton
            searchButton
        }
        .padding(.leading, 2)
        .padding(.trailing, 12)
        .frame(height: HeaderRow<EmptyView>.height)
        .fixedSize()
    }

    /// ディスク全体を見ている時は名前を出さない。ほかの場所の時は、全体ではないと分かるように出す
    private var placeName: String? {
        guard let root = model.root else { return "対象を選ぶ" }
        if root == Paths.dataVolume { return nil }
        if root == NSHomeDirectory() { return "ホーム" }
        return (root as NSString).lastPathComponent
    }

    private var lastScan: String? {
        guard model.tree != nil, let time = model.lastScan else { return nil }
        return "最終スキャン " + time.formatted(.relative(presentation: .named))
    }

    private var scanButton: some View {
        HStack(spacing: 0) {
            Button {
                if model.isScanning { model.cancelScan() } else if model.root == nil { model.chooseFolder() }
                else { model.refresh() }
            } label: {
                HStack(spacing: 5) {
                    if let placeName {
                        Text(placeName).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110).fixedSize()
                    }
                    Image(systemName: model.isScanning ? "xmark" : "arrow.clockwise")
                    if model.isScanning { Text("中止") }
                }
                .padding(.leading, 12).padding(.trailing, 9)
                .frame(minWidth: 34, minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy && !model.isScanning)
            .help(model.isScanning ? "スキャンを中止"
                  : ["前回から変わった場所だけを調べ直します", lastScan].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityLabel(model.isScanning ? "中止" : "スキャン")
            Divider().frame(height: 16)
            Menu {
                TargetButtons()
                if let lastScan {
                    Divider()
                    Text(lastScan)
                }
            } label: {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(model.isBusy)
            .help("調べる場所を選ぶ")
            .accessibilityLabel("調べる場所")
        }
        .background(.primary.opacity(0.07), in: Capsule())
    }

    private var searchButton: some View {
        Button { model.isSearching = true } label: {
            HStack(spacing: 5) {
                Text("⌘K").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "magnifyingglass")
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.tree == nil)
        .help("アプリ、ファイル、フォルダを探す")
        .accessibilityLabel("検索")
    }
}
