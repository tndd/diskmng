import DiskmngCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        @Bindable var model = model
        // 標準のサイドバーは 180 より細くできないので、柱は自前で置く
        HStack(spacing: 0) {
            SectionRail()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { BottomBar() }
                .overlay {
                    ZStack {
                        if model.isSearching {
                            SearchPalette().transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
                        }
                    }
                    .animation(soft(0.18), value: model.isSearching)
                }
                .overlay {
                    ZStack { if isTargeted { DropHint().transition(.scale(scale: 0.98).combined(with: .opacity)) } }
                        .animation(soft(0.2), value: isTargeted)
                }
                .buttonStyle(PillStyle())
                .toolbar { RootToolbar() }
                .navigationTitle(model.section.rawValue)
                .navigationSubtitle(subtitle)
        }
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { isTargeted = $0 }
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
        .confirmationDialog("ゴミ箱を空にしますか?", isPresented: $model.confirmsEmptying) {
            Button("ゴミ箱を空にする", role: .destructive) { Task { await model.emptyTrash() } }
        } message: {
            Text("以前に捨てたものも含めて、ゴミ箱の中身"
                 + (model.trashSize.map { "(\(ByteFormat.string($0)))" } ?? "")
                 + "をすべて完全に削除します。この操作は取り消せません。")
        }
    }

    private var subtitle: String {
        guard model.tree != nil, let time = model.lastScan else { return "" }
        return "最終スキャン " + time.formatted(.relative(presentation: .named))
    }

    /// アプリを落とすと、関連ファイルごと消す画面を開く。ほかのものは場所を見せる
    private func drop(_ urls: [URL]) -> Bool {
        guard let path = urls.first?.path else { return false }
        if path.hasSuffix(".app") { model.showApp(path) } else { model.reveal(path: path) }
        return true
    }

    @ViewBuilder private var content: some View {
        // 読み込みの間も、前回の候補があれば概要はすぐに見せる
        let ready = model.tree != nil || model.section == .apps || model.section == .overview && model.candidates != nil
        ZStack {
            if model.tree != nil || ready {
                ScreenStack(blocked: !ready).opacity(model.isBuilding ? 0 : 1)
            }
            if model.isBuilding {
                ScanningView().transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if !ready {
                if model.isLoading { Waiting(title: "前回の結果を読んでいます") } else { WelcomeView() }
            }
        }
        .animation(.smooth(duration: 0.4), value: model.isBuilding)
    }
}

/// 一度開いた画面を残しておき、切り替えた時に作り直さない。選択や検索、見ていた位置もそのまま残る
private struct ScreenStack: View {
    @Environment(AppModel.self) private var model
    @State private var visited = Set<Section>()
    let blocked: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(Section.allCases) { section in
                    let on = section == model.section && !blocked
                    if on || visited.contains(section) {
                        KeptScreen(on: on, size: geometry.size) { screen(section) }
                    }
                }
            }
        }
        .onChange(of: model.section, initial: true) { _, new in visited.insert(new) }
        // 対象を変えた時は、前の対象の画面を残さない
        .onChange(of: model.root) { visited = [model.section] }
    }

    @ViewBuilder private func screen(_ section: Section) -> some View {
        switch section {
        case .overview: OverviewView()
        case .disk: if model.tree != nil { DiskView() }
        case .files: LargeFilesView()
        case .apps: AppsView()
        case .growth: if model.tree != nil { GrowthView() }
        }
    }
}

/// 隠れている間は大きさを変えない。ウィンドウの大きさを変えた時に、見えない画面まで並べ直さないため
private struct KeptScreen<Content: View>: View {
    @State private var held: CGSize?
    let on: Bool
    let size: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        let used = on ? size : held ?? size
        content
            .frame(width: used.width, height: used.height)
            // 現れる側だけをごく短く動かす。消える側まで動かすと、2画面を描き続けて重くなる
            .animation(on ? soft(0.16) : nil) { $0.opacity(on ? 1 : 0) }
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
            .environment(\.isScreenVisible, on)
            .onChange(of: used, initial: true) { held = used }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
    }
}

private struct ScreenVisibleKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// 今見えている画面か。見えていない間は、重い集計を始めない
    var isScreenVisible: Bool {
        get { self[ScreenVisibleKey.self] }
        set { self[ScreenVisibleKey.self] = newValue }
    }
}

/// 画面ごとに項目を変えると、切り替えのたびに組み直されて遅くなる。どの画面でも同じものだけを置く
private struct RootToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    private var targetName: String {
        guard let root = model.root else { return "対象を選ぶ" }
        if root == Paths.dataVolume { return "ディスク全体" }
        if root == NSHomeDirectory() { return "ホーム" }
        return (root as NSString).lastPathComponent
    }

    var body: some ToolbarContent {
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
            Button("検索", systemImage: "magnifyingglass") { model.isSearching = true }
                .help("アプリ、ファイル、フォルダを探す(⌘K)")
                .disabled(model.tree == nil)
        }
        ToolbarItem {
            if model.isScanning {
                Button("中止", systemImage: "xmark.circle") { model.cancelScan() }
            } else {
                Button("スキャン", systemImage: "arrow.clockwise") { model.refresh() }
                    .labelStyle(.titleAndIcon)
                    .help("前回から変わった場所だけを調べ直します")
                    .disabled(model.root == nil || model.isBusy)
            }
        }
    }
}

/// アプリを重ねている間の案内
private struct DropHint: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        EmptyNote(symbol: "square.and.arrow.down", title: "ここに落としてください",
                  note: "アプリなら関連ファイルごと消す準備をし、ほかのものは場所を見せます。")
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [8, 6])) }
            .padding(16)
            .allowsHitTesting(false)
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
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 104, height: 104)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("ディスクの空きを取り戻しましょう").font(.largeTitle.bold())
                Text("何が場所を取っているかを調べ、消してよいものを理由つきで示します。\nスキャンは読み取るだけで、何も消しません。")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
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
        .padding(24)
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
