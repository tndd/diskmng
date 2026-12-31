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
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        if !model.cart.isEmpty && model.section != .overview { CartBar() }
                        if model.isScanning { scanBar }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Menu {
                            TargetButtons()
                        } label: {
                            Label(targetName, systemImage: "folder")
                        }
                        .disabled(model.isScanning)
                        .labelStyle(.titleAndIcon)
                    }
                    ToolbarItem {
                        if model.isScanning {
                            Button("中止", systemImage: "xmark.circle") { model.cancelScan() }
                        } else {
                            Button("更新", systemImage: "arrow.clockwise") { model.refresh() }
                                .disabled(model.root == nil)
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
            Text("走査した後にファイルが増えたか、書き換わりました。\n"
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
        guard !model.isScanning, let tree = model.tree else { return "" }
        let unreadable = tree.unreadableCount > 0 ? "・未計測のフォルダ \(tree.unreadableCount.formatted())" : ""
        return model.status + unreadable
    }

    private var targetName: String {
        guard let root = model.root else { return "対象を選ぶ" }
        if root == Paths.dataVolume { return "ディスク全体" }
        if root == NSHomeDirectory() { return "ホーム" }
        return (root as NSString).lastPathComponent
    }

    @ViewBuilder private var content: some View {
        if model.section == .apps {
            AppsView()
        } else if model.tree == nil {
            if model.isScanning { ScanningView() } else { WelcomeView() }
        } else {
            switch model.section {
            case .overview: OverviewView()
            case .disk: DiskView()
            case .growth: GrowthView()
            case .developer: DeveloperView()
            case .apps: EmptyView()
            }
        }
    }

    private var scanBar: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if let progress = model.progress {
                Text("\(progress.files.formatted())ファイル / \(ByteFormat.string(progress.size))").monospacedDigit()
            }
            Text(model.status)
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

/// システム設定のような、色の付いた角丸のアイコンと大きめの文字
struct SidebarLabel: View {
    let section: Section

    private var color: Color {
        switch section {
        case .overview: .purple
        case .disk: .gray
        case .growth: .green
        case .apps: .blue
        case .developer: .orange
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
        VStack(spacing: 16) {
            Image(systemName: "chart.pie").font(.system(size: 56)).foregroundStyle(.tint)
            Text("走査する対象を選んでください").font(.title2)
            HStack { TargetButtons() }.controlSize(.large)
            if !model.hasFullDiskAccess { AccessNotice().frame(maxWidth: 520) }
        }
        .padding(40)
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

/// 走査中は、最上位のフォルダの大きさを順次描く
struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let buckets = (model.progress?.buckets ?? []).filter { $0.size > 0 }.sorted { $0.size > $1.size }
        Canvas { context, size in
            let rects = Treemap.layout(buckets.map { Double($0.size) }, in: CGRect(origin: .zero, size: size))
            for (index, rect) in rects.enumerated() where rect.width > 1 && rect.height > 1 {
                context.fill(cellPath(rect, depth: 0), with: .color(Palette.branch(
                    model.colorIndex((model.root ?? "") + "/" + buckets[index].name), depth: 0)))
                drawLabel(context, buckets[index].name, ByteFormat.string(buckets[index].size), in: rect)
            }
        }
        .padding(12)
        .overlay { if buckets.isEmpty { ProgressView("読み込んでいます") } }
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
            Button("完全に削除…", role: .destructive) { confirmPermanent = true }
            Button("ゴミ箱に入れる") {
                Task { await model.remove(model.cart, permanently: false) }
            }
            .buttonStyle(.borderedProminent)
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
        List(model.cart) { item in
            HStack {
                VStack(alignment: .leading) {
                    Text((item.path as NSString).lastPathComponent)
                    Text(Paths.display(item.path)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                SafetyBadge(level: model.verdict(item.path).level)
                Text(ByteFormat.string(item.size)).monospacedDigit()
                Button("外す", systemImage: "minus.circle") { model.removeFromCart(item.path) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
        .frame(width: 520, height: 320)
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
