import AppKit
import DiskmngCore
import SwiftUI

struct AppsView: View {
    enum Page: String, CaseIterable { case installed = "アプリ", leftovers = "残骸" }
    enum Order: String, CaseIterable { case size = "大きい順", used = "眠っている順", name = "名前順" }

    @Environment(AppModel.self) private var model
    @State private var page = Page.installed
    @State private var order = Order.size
    @State private var search = ""
    @State private var sleepingOnly = false
    @State private var showSystem = false
    @State private var selected: AppInfo.ID?
    @State private var related: [RelatedFile] = []
    @State private var leftovers: [RelatedFile] = []
    @State private var checked = Set<String>()
    @State private var searching = false
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PillPicker(selection: $page, options: Page.allCases.map { ($0, $0.rawValue) })
                if page == .installed {
                    SearchField(prompt: "アプリを探す", text: $search).frame(maxWidth: 220)
                }
                Spacer()
                if searching || model.isLoadingApps { ProgressView().controlSize(.small) }
                if page == .installed {
                    PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            if page == .installed {
                chips
                HStack(spacing: 0) {
                    launchpad
                    if selected != nil {
                        detail
                            .frame(width: 340)
                            .frame(maxHeight: .infinity)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.08))
                            }
                            .padding([.trailing, .bottom], 12)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .clipped()
            } else {
                leftoverList
            }
        }
        .task { await model.loadApps() }
        .onChange(of: page) {
            checked = []
            selected = nil
            if page == .leftovers { Task { await loadLeftovers() } }
        }
        .onChange(of: selected) { Task { await loadRelated() } }
        .confirmationDialog("\(checked.count)項目をゴミ箱に入れますか?", isPresented: $confirm) {
            Button("ゴミ箱に入れる", role: .destructive) { Task { await uninstall() } }
        } message: {
            Text("ゴミ箱を空にするまでは元に戻せます。")
        }
    }

    /// 半年以上使っていないアプリ。使った記録がないものは、分からないので含めない
    private func isSleeping(_ app: AppInfo) -> Bool {
        app.lastUsed.map { -$0.timeIntervalSinceNow > Double(Cleanup.staleAge) } ?? false
    }

    private var visible: [AppInfo] { model.apps.filter { showSystem || !$0.isSystem } }

    private var sorted: [AppInfo] {
        let apps = visible.filter {
            (!sleepingOnly || isSleeping($0)) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
        return switch order {
        case .size: apps.sorted { total($0) > total($1) }
        case .used: apps.sorted { ($0.lastUsed ?? .distantFuture) < ($1.lastUsed ?? .distantFuture) }
        case .name: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func total(_ app: AppInfo) -> Int64 { app.size + (model.appData[app.id] ?? 0) }

    private var chips: some View {
        let sleeping = visible.filter(isSleeping)
        return HStack(spacing: 8) {
            if !sleeping.isEmpty || sleepingOnly {
                FilterChip(title: "💤 眠っているアプリ", detail: "\(sleeping.count)個・"
                           + ByteFormat.string(sleeping.reduce(0) { $0 + total($1) }), on: sleepingOnly) {
                    withAnimation(.smooth) { sleepingOnly.toggle() }
                }
            }
            FilterChip(title: "macOS のアプリも表示", on: showSystem) { withAnimation(.smooth) { showSystem.toggle() } }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    private var launchpad: some View {
        let apps = sorted
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 8)], spacing: 14) {
                ForEach(apps) { app in
                    AppTile(app: app, size: total(app), measured: model.appData[app.id] != nil,
                            sleeping: isSleeping(app), selected: selected == app.id) {
                        withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                            selected = selected == app.id ? nil : app.id
                        }
                    }
                    .contextMenu { ItemMenu(paths: [app.path]) }
                }
            }
            .padding(20)
            .animation(.smooth(duration: 0.35), value: apps.map(\.id))
        }
        .overlay {
            if apps.isEmpty && !model.isLoadingApps {
                EmptyNote(symbol: "sparkles", title: "該当するアプリはありません")
            }
        }
        // Launchpad のように、後ろにテーマの色をうっすら敷く
        .background {
            LinearGradient(colors: [model.theme.mark(0).opacity(0.14), model.theme.mark(3).opacity(0.05),
                                    model.theme.mark(2).opacity(0.1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding([.horizontal, .bottom], 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var detail: some View {
        if let app = model.apps.first(where: { $0.id == selected }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title3.bold())
                        Text(app.lastUsed.map { "\($0.formatted(.relative(presentation: .numeric)))に使用" }
                             ?? "使った記録なし").font(.callout).foregroundStyle(.secondary)
                        Text(app.bundleID).font(.caption).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        if app.isSystem {
                            Label("macOS のアプリは削除できません", systemImage: "lock.fill")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                    Spacer(minLength: 0)
                    Button("閉じる", systemImage: "xmark.circle.fill") { withAnimation(.smooth) { selected = nil } }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(16)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        toggle(path: app.path, size: app.size, note: "アプリ本体")
                        ForEach(related) { file in
                            toggle(path: file.path, size: file.size, note: file.confidence.rawValue)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                footer(disabled: app.isSystem)
            }
        } else {
            EmptyNote(symbol: "square.grid.2x2", title: "アプリを選んでください", note: "一緒に消せる関連ファイルも表示します。")
        }
    }

    private var leftoverList: some View {
        VStack(spacing: 0) {
            Text("対応するアプリが見つからないデータです。コマンドラインの道具が使っている場合もあるので、確認してから削除してください。")
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 12)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(leftovers) { file in toggle(path: file.path, size: file.size, note: "要確認") }
                }
                .padding(.horizontal, 16)
            }
            footer(disabled: false)
        }
    }

    private func toggle(path: String, size: Int64, note: String) -> some View {
        RowSurface(selected: checked.contains(path)) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { checked.contains(path) },
                    set: { if $0 { checked.insert(path) } else { checked.remove(path) } })
                ) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text(Paths.short(path)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ByteFormat.string(size)).fontWeight(.medium).monospacedDigit()
                            Text(note).font(.caption2).foregroundStyle(.secondary)
                        }
                        .fixedSize()
                    }
                }
                .toggleStyle(RoundCheckStyle())
            }
        }
        .contextMenu { Button("Finder で表示") { model.showInFinder([path]) } }
    }

    private func footer(disabled: Bool) -> some View {
        HStack {
            Spacer()
            Button("選んだものをゴミ箱へ…") { confirm = true }
                .buttonStyle(PillStyle(prominent: true))
                .disabled(disabled || checked.isEmpty)
        }
        .padding(12)
    }

    private func loadRelated() async {
        related = []
        checked = []
        guard let app = model.apps.first(where: { $0.id == selected }) else { return }
        let found = await Task.detached { AppCatalog().relatedFiles(for: app) }.value
        guard selected == app.id else { return }
        related = found
        if !app.isSystem { checked = Set(found.filter(\.preselected).map(\.path) + [app.path]) }
    }

    private func loadLeftovers() async {
        searching = true
        leftovers = await Task.detached {
            let catalog = AppCatalog()
            return catalog.leftovers(installed: catalog.installedIDs()) {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
        }.value
        searching = false
    }

    private func uninstall() async {
        if let app = model.apps.first(where: { $0.id == selected }),
           !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
            model.message = "\(app.name) を終了してから削除してください"
            return
        }
        let known = Dictionary((related + leftovers).map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        let targets = checked.compactMap { path in
            CartItem(path: path, size: known[path] ?? model.apps.first { $0.path == path }?.size ?? 0)
        }
        await model.remove(targets, permanently: false)
        checked = []
        selected = nil
        if page == .leftovers { await loadLeftovers() } else { withAnimation(.smooth) { model.forgetMissingApps() } }
    }
}

/// Launchpad のように並べるアプリ1つ分
struct AppTile: View {
    @State private var hovering = false
    let app: AppInfo
    let size: Int64
    /// 関連するデータまで測り終えたか
    let measured: Bool
    let sleeping: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                    .frame(width: 72, height: 72)
                    .saturation(sleeping ? 0.45 : 1)
                    .opacity(sleeping ? 0.8 : 1)
                    .overlay(alignment: .topTrailing) {
                        if sleeping { Text("💤").font(.title3).offset(x: 6, y: -4) }
                    }
                    .scaleEffect(hovering ? 1.1 : 1)
                    .shadow(color: .black.opacity(hovering ? 0.25 : 0), radius: 8, y: 4)
                Text(app.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(ByteFormat.string(size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .opacity(measured ? 1 : 0.5)
            }
            .padding(.vertical, 10).padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                shape.fill(.tint.opacity(selected ? 0.18 : 0))
                shape.strokeBorder(.tint.opacity(selected ? 0.7 : 0), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(duration: 0.3, bounce: 0.5), value: hovering)
        .help(app.lastUsed.map { "\(app.name)・\($0.formatted(.relative(presentation: .numeric)))に使用" } ?? app.name)
        .accessibilityLabel("\(app.name)、\(ByteFormat.string(size))" + (sleeping ? "、半年以上使っていません" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
