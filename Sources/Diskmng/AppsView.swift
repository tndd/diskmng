import AppKit
import DiskmngCore
import SwiftUI

struct AppsView: View {
    enum Page: String, CaseIterable { case installed = "アプリ", leftovers = "残骸" }
    enum Order: String, CaseIterable { case size = "サイズ順", used = "使っていない順", name = "名前順" }

    @Environment(AppModel.self) private var model
    @State private var page = Page.installed
    @State private var order = Order.size
    @State private var search = ""
    @State private var apps: [AppInfo] = []
    @State private var dataSizes: [String: Int64] = [:]
    @State private var selected: AppInfo.ID?
    @State private var related: [RelatedFile] = []
    @State private var leftovers: [RelatedFile] = []
    @State private var checked = Set<String>()
    @State private var loading = false
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("種類", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                if page == .installed {
                    TextField("アプリを探す", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                    Picker("並び順", selection: $order) {
                        ForEach(Order.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .fixedSize()
                }
            }
            .padding(12)
            if page == .installed {
                HSplitView {
                    appList.frame(minWidth: 260)
                    detail.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                leftoverList
            }
        }
        .task { await loadApps() }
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

    private var sorted: [AppInfo] {
        let apps = search.isEmpty ? apps : apps.filter { $0.name.localizedStandardContains(search) }
        return switch order {
        case .size: apps.sorted { total($0) > total($1) }
        case .used: apps.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .name: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func total(_ app: AppInfo) -> Int64 { app.size + (dataSizes[app.id] ?? 0) }

    private var appList: some View {
        List(sorted, selection: $selected) { app in
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading) {
                    Text(app.name)
                    Text(app.lastUsed.map { "最後に使った日 \($0.formatted(date: .numeric, time: .omitted))" }
                         ?? "使った記録なし")
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text(ByteFormat.string(total(app))).monospacedDigit()
                    if dataSizes[app.id] == nil { Text("本体のみ").font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .tag(app.id)
        }
    }

    @ViewBuilder private var detail: some View {
        if let app = apps.first(where: { $0.id == selected }) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading) {
                    Text(app.name).font(.title2)
                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if app.isSystem {
                        Label("macOS のアプリは削除できません", systemImage: "lock.fill").foregroundStyle(.red)
                    }
                }
                .padding(12)
                List {
                    toggle(path: app.path, size: app.size, note: "アプリ本体")
                    ForEach(related) { file in
                        toggle(path: file.path, size: file.size, note: file.confidence.rawValue)
                    }
                }
                footer(disabled: app.isSystem)
            }
        } else {
            ContentUnavailableView("アプリを選んでください", systemImage: "square.grid.2x2")
        }
    }

    private var leftoverList: some View {
        VStack(spacing: 0) {
            Text("対応するアプリが見つからないデータです。コマンドラインの道具が使っている場合もあるので、確認してから削除してください。")
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
            List(leftovers) { file in
                toggle(path: file.path, size: file.size, note: "要確認")
            }
            footer(disabled: false)
        }
    }

    private func toggle(path: String, size: Int64, note: String) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { checked.contains(path) },
                set: { if $0 { checked.insert(path) } else { checked.remove(path) } })
            ) {
                VStack(alignment: .leading) {
                    Text((path as NSString).lastPathComponent)
                    Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text(note).font(.caption).foregroundStyle(.secondary)
            Text(ByteFormat.string(size)).monospacedDigit().frame(width: 90, alignment: .trailing)
        }
        .contextMenu { Button("Finder で表示") { model.showInFinder([path]) } }
    }

    private func footer(disabled: Bool) -> some View {
        HStack {
            Spacer()
            Button("選んだものをゴミ箱へ…") { confirm = true }
                .buttonStyle(.borderedProminent)
                .disabled(disabled || checked.isEmpty)
        }
        .padding(12)
    }

    private func loadApps() async {
        loading = true
        let found = await Task.detached { AppCatalog().apps() }.value
        apps = found
        // データの大きさは後から足していく
        for app in found {
            if Task.isCancelled { break }
            let size = await Task.detached {
                AppCatalog().relatedFiles(for: app).filter(\.preselected).reduce(Int64(0)) { $0 + $1.size }
            }.value
            dataSizes[app.id] = size
        }
        loading = false
    }

    private func loadRelated() async {
        related = []
        checked = []
        guard let app = apps.first(where: { $0.id == selected }) else { return }
        let found = await Task.detached { AppCatalog().relatedFiles(for: app) }.value
        guard selected == app.id else { return }
        related = found
        if !app.isSystem { checked = Set(found.filter(\.preselected).map(\.path) + [app.path]) }
    }

    private func loadLeftovers() async {
        loading = true
        leftovers = await Task.detached {
            let catalog = AppCatalog()
            return catalog.leftovers(installed: catalog.installedIDs()) {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
        }.value
        loading = false
    }

    private func uninstall() async {
        if let app = apps.first(where: { $0.id == selected }),
           !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
            model.message = "\(app.name) を終了してから削除してください"
            return
        }
        let known = Dictionary((related + leftovers).map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        let targets = checked.compactMap { path in
            CartItem(path: path, size: known[path] ?? apps.first { $0.path == path }?.size ?? 0)
        }
        await model.remove(targets, permanently: false)
        checked = []
        selected = nil
        if page == .leftovers { await loadLeftovers() } else { await loadApps() }
    }
}
