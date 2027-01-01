import AppKit
import DiskmngCore
import SwiftUI

struct AppsView: View {
    enum Order: String, CaseIterable { case size = "大きい順", used = "眠っている順", name = "名前順" }

    @Environment(AppModel.self) private var model
    @State private var order = Order.size
    @State private var search = ""
    @State private var sleepingOnly = false
    @State private var showSystem = false

    private var library: AppLibrary { model.library }

    var body: some View {
        @Bindable var library = model.library
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PillPicker(selection: $library.showsLeftovers, options: [(false, "アプリ"), (true, "残骸")])
                if !library.showsLeftovers {
                    SearchField(prompt: "アプリを探す", text: $search).frame(maxWidth: 220)
                }
                Spacer()
                if library.isLoading || library.showsLeftovers && library.leftovers == nil { Orbit() }
                if !library.showsLeftovers {
                    PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            if !library.showsLeftovers {
                chips
                HStack(spacing: 0) {
                    launchpad
                    if library.current != nil {
                        detail
                            .frame(width: 340)
                            .frame(maxHeight: .infinity)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.08))
                            }
                            .padding(.trailing, 12).padding(.bottom, BottomBar.room)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .clipped()
            } else {
                leftoverList
            }
        }
        .task { await library.load() }
    }

    /// 半年以上使っていないアプリ。使った記録がないものは、分からないので含めない
    private func isSleeping(_ app: AppInfo) -> Bool {
        app.lastUsed.map { -$0.timeIntervalSinceNow > Double(Cleanup.staleAge) } ?? false
    }

    private var visible: [AppInfo] { library.apps.filter { showSystem || !$0.isSystem } }

    private var sorted: [AppInfo] {
        let apps = visible.filter {
            (!sleepingOnly || isSleeping($0)) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
        return switch order {
        case .size: apps.sorted { library.total($0) > library.total($1) }
        case .used: apps.sorted { ($0.lastUsed ?? .distantFuture) < ($1.lastUsed ?? .distantFuture) }
        case .name: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private var chips: some View {
        let sleeping = visible.filter(isSleeping)
        return HStack(spacing: 8) {
            if !sleeping.isEmpty || sleepingOnly {
                FilterChip(title: "💤 眠っているアプリ", detail: "\(sleeping.count)個・"
                           + ByteFormat.string(sleeping.reduce(0) { $0 + library.total($1) }), on: sleepingOnly) {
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
                    AppTile(app: app, size: library.total(app), measured: library.data[app.id] != nil,
                            sleeping: isSleeping(app), selected: library.selected == app.id) {
                        withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                            library.select(library.selected == app.id ? nil : app.id)
                        }
                    }
                    .contextMenu { Button("Finder で表示", systemImage: "folder") { model.showInFinder([app.path]) } }
                }
            }
            .padding(20)
            .padding(.bottom, BottomBar.room)
            .animation(.smooth(duration: 0.35), value: apps.map(\.id))
        }
        .overlay {
            if apps.isEmpty && !library.isLoading {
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
        if let app = library.current {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: AppIcon.image(app.path)).resizable().frame(width: 60, height: 60)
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
                    Button("閉じる", systemImage: "xmark.circle.fill") { withAnimation(.smooth) { library.select(nil) } }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(16)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        toggle(path: app.path, size: app.size, note: "アプリ本体")
                        if library.isFinding { GhostRows(count: 3).transition(.opacity) }
                        ForEach(library.related) { file in
                            toggle(path: file.path, size: file.size, note: file.confidence.rawValue).transition(.row)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .disabled(app.isSystem)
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
                    if library.leftovers == nil { GhostRows().transition(.opacity) }
                    ForEach(library.leftovers ?? []) { file in
                        toggle(path: file.path, size: file.size, note: "要確認").transition(.row)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, BottomBar.room)
            }
        }
    }

    private func toggle(path: String, size: Int64, note: String) -> some View {
        RowSurface(selected: library.checked.contains(path)) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { library.checked.contains(path) },
                    set: { if $0 { library.checked.insert(path) } else { library.checked.remove(path) } })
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
                Image(nsImage: AppIcon.image(app.path)).resizable()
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
