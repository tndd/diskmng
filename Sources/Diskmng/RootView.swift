import DiskmngCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Section.allCases.filter { $0 != .developer }, selection: Binding(
                get: { model.section == .developer ? nil : model.section },
                set: { if let section = $0 { model.section = section } })
            ) { section in
                SidebarLabel(section: section).tag(section)
            }
            .environment(\.sidebarRowSize, .large)
            .safeAreaInset(edge: .bottom, spacing: 0) { developerRow }
            .navigationSplitViewColumnWidth(min: 160, ideal: 220)
        } detail: {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.smooth(duration: 0.5), value: isBuilding)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        if model.lastRemoval != nil || model.emptied != nil { RemovalBanner() }
                        if !model.cart.isEmpty && model.section != .overview { CartBar() }
                        if model.isScanning && !isBuilding { ScanPill() }
                    }
                }
                .buttonStyle(PillStyle())
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Menu {
                            TargetButtons()
                        } label: {
                            Label(targetName, systemImage: "folder")
                        }
                        .disabled(model.isBusy)
                        .labelStyle(.titleAndIcon)
                    }
                    ToolbarItem {
                        if model.isScanning {
                            Button("中止", systemImage: "xmark.circle") { model.cancelScan() }
                        } else {
                            Button("スキャン", systemImage: "arrow.clockwise") { model.refresh() }
                                .labelStyle(.titleAndIcon)
                                .help("前回から変わった場所だけを調べ直します")
                                .disabled(model.root == nil || model.isLoading)
                        }
                    }
                }
                .navigationTitle(model.section.rawValue)
                .navigationSubtitle(subtitle)
        }
        .alert("diskmng", isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } })
        ) { Button("OK") {} } message: { Text(model.message ?? "") }
        .confirmationDialog("中身が変わっています。それでも削除しますか?", isPresented: Binding(
            get: { model.changed != nil }, set: { if !$0 { model.changed = nil } })
        ) {
            Button(model.changed?.permanently == true ? "完全に削除" : "ゴミ箱に入れる", role: .destructive) {
                Task { await model.removeChanged() }
            }
        } message: {
            Text("スキャンした後にファイルが増えたか、書き換わりました。\n"
                 + (model.changed?.items.prefix(5).map { Paths.display($0.path) }.joined(separator: "\n") ?? ""))
        }
    }

    private var developerRow: some View {
        Button {
            model.section = .developer
        } label: {
            SidebarLabel(section: .developer)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(model.section == .developer ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.section == .developer ? .isSelected : [])
        .padding(10)
    }

    private var subtitle: String {
        guard model.tree != nil, let time = model.lastScan else { return "" }
        return "最終スキャン " + time.formatted(.relative(presentation: .named))
    }

    private var targetName: String {
        guard let root = model.root else { return "対象を選ぶ" }
        if root == Paths.dataVolume { return "ディスク全体" }
        if root == NSHomeDirectory() { return "ホーム" }
        return (root as NSString).lastPathComponent
    }

    /// 全体を走査している間は、概要の代わりに組み上がる図を見せる。他の画面は前回の結果のまま使える
    private var isBuilding: Bool {
        model.isScanning && model.section != .apps
            && (model.tree == nil || model.section == .overview && model.progress?.isWhole == true)
    }

    @ViewBuilder private var content: some View {
        if isBuilding {
            ScanningView().transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else if model.section == .apps {
            AppsView()
        } else if model.tree == nil {
            if model.isLoading {
                ProgressView()
            } else {
                WelcomeView()
            }
        } else {
            switch model.section {
            case .overview: OverviewView()
            case .disk: DiskView()
            case .files: LargeFilesView()
            case .growth: GrowthView()
            case .developer: DeveloperView()
            case .apps: EmptyView()
            }
        }
    }
}

/// システム設定のような、色の付いた角丸のアイコンと大きめの文字
struct SidebarLabel: View {
    @Environment(AppModel.self) private var model
    let section: Section

    private var color: Color {
        switch section {
        case .overview, .apps: model.theme.mark(0)
        case .disk: model.theme.mark(3)
        case .files: model.theme.mark(2)
        case .growth: model.theme.mark(1)
        case .developer: .gray
        }
    }

    /// アプリは App Store の「A」のアイコンを、この Mac から読んで使う
    private static let appStore = NSWorkspace.shared.icon(forFile: "/System/Applications/App Store.app")

    @ViewBuilder private var icon: some View {
        if section == .apps {
            // システムのアイコンは周りに余白があるので、少し大きく描いて他と揃える
            Image(nsImage: Self.appStore).resizable().frame(width: 32, height: 32).frame(width: 26, height: 26)
        } else {
            Image(systemName: section.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            icon.accessibilityHidden(true)
            Text(section.rawValue).font(.system(size: 15))
        }
        .padding(.vertical, 3)
    }
}

struct TargetButtons: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("ホーム") { model.select(root: NSHomeDirectory()) }
        Button("ディスク全体") { model.select(root: Paths.dataVolume) }
        Button("フォルダを選ぶ…") { model.chooseFolder() }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("ディスクの空きを取り戻しましょう").font(.largeTitle.bold())
                Text("何が場所を取っているかを調べ、消してよいものを理由つきで示します。\nスキャンは読み取るだけで、何も消しません。")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.select(root: Paths.dataVolume)
            } label: {
                Text("ディスク全体をスキャン").frame(minWidth: 220).padding(.vertical, 4)
            }
            .buttonStyle(PillStyle(prominent: true))
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            HStack {
                Button("ホームだけ") { model.select(root: NSHomeDirectory()) }
                Button("フォルダを選ぶ…") { model.chooseFolder() }
            }
            Text("ファイルの量によって、数十秒から1分ほどかかります").font(.caption).foregroundStyle(.secondary)
            if !model.hasFullDiskAccess { AccessNotice().frame(maxWidth: 520) }
        }
        .padding(40)
    }
}

/// 削除の結果。ゴミ箱に入れただけでは空きが増えないので、続きの操作をここに出す
struct RemovalBanner: View {
    @Environment(AppModel.self) private var model
    @State private var confirmEmpty = false

    var body: some View {
        if let freed = model.emptied {
            ActionBar {
                DoneMark()
                VStack(alignment: .leading) {
                    Text("\(ByteFormat.string(freed)) の空きを取り戻しました").font(.headline)
                    Text("ゴミ箱は空です").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("閉じる", systemImage: "xmark") { model.dismissRemoval() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        } else if let removal = model.lastRemoval {
            ActionBar {
                DoneMark()
                VStack(alignment: .leading) {
                    Text("\(removal.count)項目(\(ByteFormat.string(removal.size)))を"
                         + (removal.freed == nil ? "ゴミ箱に入れました" : "削除しました")).font(.headline)
                    Text(removal.freed.map { "空き容量が \(ByteFormat.string($0)) 増えました" }
                         ?? "ゴミ箱を空にすると、空き容量が増えます")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if removal.freed == nil {
                    if !removal.trashed.isEmpty {
                        Button("元に戻す") { Task { await model.undoRemoval() } }
                    }
                    Button("ゴミ箱を空にする…") { confirmEmpty = true }
                        .disabled(model.trashSize == nil || model.isEmptyingTrash)
                }
                Button("閉じる", systemImage: "xmark") { model.dismissRemoval() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .disabled(model.isBusy)
            .modifier(EmptyTrashDialog(isPresented: $confirmEmpty))
        }
    }
}

/// 終わったことを知らせる、弾むチェック
struct DoneMark: View {
    @State private var done = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
            .symbolEffect(.bounce, value: done)
            .onAppear { done = true }
    }
}

struct EmptyTrashDialog: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("ゴミ箱を空にしますか?", isPresented: $isPresented) {
            Button("ゴミ箱を空にする", role: .destructive) { Task { await model.emptyTrash() } }
        } message: {
            Text("以前に捨てたものも含めて、ゴミ箱の中身"
                 + (model.trashSize.map { "(\(ByteFormat.string($0)))" } ?? "")
                 + "をすべて完全に削除します。この操作は取り消せません。")
        }
    }
}

struct AccessNotice: View {
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("フルディスクアクセスは任意です", systemImage: "lock")
                    .font(.headline)
                Text("許可しなくても使えます。ただしメールや他のアプリのデータなど、macOS が保護している場所は「未計測」になり、合計が実際より小さくなります。含めたい場合は、システム設定の「プライバシーとセキュリティ > フルディスクアクセス」で diskmng を許可してください。")
                    .fixedSize(horizontal: false, vertical: true)
                Button("システム設定を開く") {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}

struct CartBar: View {
    @Environment(AppModel.self) private var model
    @State private var showList = false
    @State private var confirmPermanent = false

    var body: some View {
        ActionBar {
            Image(systemName: "basket").font(.title3)
            VStack(alignment: .leading) {
                Text("回収かご: \(model.cart.count)項目 / \(ByteFormat.string(model.cartSize))").font(.headline)
                Text(model.reclaimable.map { "削除で空く見込み \(ByteFormat.string($0))" } ?? "見込みを計算中")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("中身") { showList.toggle() }
                .popover(isPresented: $showList) { list }
            Spacer()
            Button("空にする") { model.emptyCart() }
            PermanentMenu { confirmPermanent = true }
            Button("ゴミ箱に入れる") {
                Task { await model.remove(model.cart, permanently: false) }
            }
            .buttonStyle(PillStyle(prominent: true))
        }
        .disabled(model.isScanning)
        .confirmationDialog("\(model.cart.count)項目を完全に削除しますか?", isPresented: $confirmPermanent) {
            Button("完全に削除", role: .destructive) {
                Task { await model.remove(model.cart, permanently: true) }
            }
        } message: {
            Text("この操作は取り消せません。")
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(model.cart) { item in
                    RowSurface {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(Paths.short(item.path)).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            SafetyBadge(level: model.verdict(item.path).level)
                            Text(ByteFormat.string(item.size)).bold().monospacedDigit()
                            Button("外す", systemImage: "minus.circle.fill") { model.removeFromCart(item.path) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                }
            }
            .padding(12)
        }
        .frame(width: 540, height: 340)
    }
}

/// 取り消せない操作は、隣のボタンと押し間違えないようにメニューの中に置く
struct PermanentMenu: View {
    let action: () -> Void

    var body: some View {
        Menu("その他の操作", systemImage: "ellipsis.circle") {
            Button("完全に削除…", role: .destructive, action: action)
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// 画面下の操作の帯。macOS 26 以降は浮かぶガラス、それより前は下に固定した帯
struct ActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            HStack(spacing: 12) { content }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .capsule)
                .padding(12)
        } else {
            fixed
        }
        #else
        fixed
        #endif
    }

    private var fixed: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) { content }.padding(12)
        }
        .background(.bar)
    }
}
