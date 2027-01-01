import DiskmngCore
import SwiftUI

/// ⌘K で開く検索。アプリ、大きなファイル、フォルダをまとめて探す
struct SearchPalette: View {
    private struct Hit: Identifiable {
        enum Kind { case app, file, folder }
        var kind: Kind
        var path: String
        var title: String
        var size: Int64
        var id: String { path }
    }

    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var hits: [Hit] = []
    @State private var index = 0
    /// hits を集めた時の文字
    @State private var searched = ""

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).contentShape(Rectangle()).onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    ZStack {
                        if searched != text { Orbit() } else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
                    }
                    .frame(width: 20, height: 20)
                    TextField("アプリ、ファイル、フォルダを探す", text: $text)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit { open() }
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                }
                .font(.title3)
                .padding(16)
                if !text.isEmpty {
                    Divider()
                    if hits.isEmpty && searched != text {
                        GhostRows(count: 3).padding(8)
                    } else if hits.isEmpty {
                        Text("見つかりませんでした").foregroundStyle(.secondary).padding(20)
                    } else {
                        list
                    }
                }
            }
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.top, 60).padding(.horizontal, 24)
        }
        .onAppear { focused = true }
        .onExitCommand { close() }
        .task { await model.library.load() }
        .task(id: text) {
            // 打っている途中では探さない
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { await search() }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { number, hit in
                        RowSurface(selected: number == index, card: false) { row(hit) }
                            .onTapGesture { index = number; open() }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { index = number; open() }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: index) { _, new in if hits.indices.contains(new) { proxy.scrollTo(hits[new].id) } }
        }
    }

    private func row(_ hit: Hit) -> some View {
        HStack(spacing: 12) {
            if hit.kind == .app {
                Image(nsImage: AppIcon.image(hit.path)).resizable().frame(width: 26, height: 26)
            } else {
                IconTile(symbol: hit.kind == .folder ? "folder" : FileKind(name: hit.path).symbol,
                         color: model.theme.mark(model.colors.index(hit.path)), size: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(hit.title).lineLimit(1).truncationMode(.middle)
                Text(Paths.short(hit.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(ByteFormat.string(hit.size)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func close() { model.isSearching = false }

    private func move(_ step: Int) -> KeyPress.Result {
        index = min(max(0, hits.count - 1), max(0, index + step))
        return .handled
    }

    private func open() {
        guard hits.indices.contains(index) else { return }
        let hit = hits[index]
        close()
        if hit.kind == .app { model.showApp(hit.path) } else { model.reveal(path: hit.path) }
    }

    private func search() async {
        let query = text
        guard !query.isEmpty, let tree = model.tree else {
            searched = text
            return hits = []
        }
        let library = model.library
        let apps = library.apps.filter { $0.name.localizedStandardContains(query) }.prefix(5)
            .map { Hit(kind: .app, path: $0.path, title: $0.name, size: library.total($0)) }
        let files = (model.largeFiles ?? []).filter { $0.title.localizedStandardContains(query) }.prefix(6)
            .map { Hit(kind: .file, path: $0.paths[0], title: $0.title, size: $0.size) }
        let folders = await Task.detached { FolderSearch.find(query, in: tree) }.value
            .map { Hit(kind: .folder, path: $0.path, title: ($0.path as NSString).lastPathComponent, size: $0.size) }
        guard !Task.isCancelled, query == text else { return }
        // アプリ本体は、フォルダとしても見つかる
        var seen = Set<String>()
        withAnimation(soft(0.2)) {
            hits = (apps + files + folders).filter { seen.insert(Paths.display($0.path)).inserted }
            searched = query
        }
        index = 0
    }
}
