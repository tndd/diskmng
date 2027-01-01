import DiskmngCore
import QuickLook
import SwiftUI

extension FileKind {
    var symbol: String {
        switch self {
        case .model: "brain"
        case .disk: "externaldrive.fill"
        case .video: "film.fill"
        case .archive: "archivebox.fill"
        case .media: "photo.fill"
        case .other: "doc.fill"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .model: theme.mark(0)
        case .video: theme.mark(3)
        case .disk: theme.mark(1)
        case .archive: theme.mark(2)
        case .media: theme.mark(4)
        case .other: .gray
        }
    }
}

/// 走査で見つけた 50MB 以上のファイルを、場所に関係なく並べる
struct LargeFilesView: View {
    enum Order: String, CaseIterable { case size = "大きい順", old = "古い順", name = "名前順" }

    @Environment(AppModel.self) private var model
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var files: [LargeFile]?
    @State private var search = ""
    @State private var oldOnly = false
    @State private var kind: FileKind?
    @State private var order = Order.size
    @State private var selection = Set<String>()
    @State private var preview: URL?

    /// 種類で絞る前の一覧。種類ごとの合計にも使う
    private var matched: [LargeFile] {
        let limit = Int64(Date().timeIntervalSince1970) - Cleanup.staleAge
        return (files ?? []).filter { file in
            (!oldOnly || file.modified < limit) && (search.isEmpty || file.title.localizedStandardContains(search)
                || Paths.display(file.paths[0]).localizedStandardContains(search))
        }
    }

    private func sorted(_ list: [LargeFile]) -> [LargeFile] {
        switch order {
        case .size: list
        case .old: list.sorted { $0.modified < $1.modified }
        case .name: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func total(_ list: [LargeFile]) -> Int64 { list.reduce(0) { $0 + $1.size } }

    var body: some View {
        let matched = matched
        let list = sorted(kind == nil ? matched : matched.filter { $0.kind == kind })
        let largest = Double(list.map(\.size).max() ?? 1)
        // 絞り込みで見えなくなったものは、消す対象にしない
        let chosen = list.filter { selection.contains($0.id) }
        VStack(spacing: 0) {
            header(matched)
            if files == nil {
                ProgressView().frame(maxHeight: .infinity)
            } else if list.isEmpty {
                EmptyNote(symbol: "sparkles", title: "該当するファイルはありません",
                          note: "ホームの中の 50MB 以上のファイルが対象です。")
            } else {
                CardList(items: list, selection: $selection,
                         preview: { preview = URL(fileURLWithPath: $0.paths[0]) },
                         paths: \.paths) { row($0, largest: largest) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !chosen.isEmpty { bar(chosen) }
        }
        .quickLookPreview($preview)
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            guard let tree = model.tree else { return }
            let rules = model.rules
            let found = await Task.detached {
                LargeFile.group(Cleanup.largeFiles(tree, rules: rules) { FileManager.default.fileExists(atPath: $0) }) {
                    var st = stat()
                    return lstat($0, &st) == 0 ? Int64(st.st_blocks) * 512 : nil
                }
            }.value
            files = found
            selection.formIntersection(found.map(\.id))
        }
    }

    private func header(_ matched: [LargeFile]) -> some View {
        let groups = FileKind.allCases.map { kind in (kind, total(matched.filter { $0.kind == kind })) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        let all = total(matched)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(ByteFormat.string(all)).font(.title.bold()).monospacedDigit()
                    .contentTransition(.numericText())
                Text("\(matched.count)件の大きなファイル").foregroundStyle(.secondary)
                Spacer()
                PillPicker(selection: $order, options: Order.allCases.map { ($0, $0.rawValue) })
            }
            GeometryReader { geometry in
                HStack(spacing: 3) {
                    ForEach(groups, id: \.0) { group in
                        group.0.color(model.theme)
                            .opacity(kind == nil || kind == group.0 ? 1 : 0.25)
                            .frame(width: max(3, (geometry.size.width - CGFloat(groups.count) * 3)
                                              * Double(group.1) / Double(max(1, all))))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(groups, id: \.0) { group in
                        FilterChip(title: group.0.rawValue, detail: ByteFormat.string(group.1),
                                   color: group.0.color(model.theme), on: kind == group.0) {
                            kind = kind == group.0 ? nil : group.0
                        }
                    }
                }
                .padding(1)
            }
            HStack(spacing: 10) {
                SearchField(prompt: "名前や場所で探す", text: $search).frame(maxWidth: 300)
                FilterChip(title: "半年以上変更なし", on: oldOnly) { oldOnly.toggle() }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .animation(.snappy, value: kind)
        .animation(.snappy, value: oldOnly)
    }

    private func row(_ file: LargeFile, largest: Double) -> some View {
        let color = file.kind.color(model.theme)
        return HStack(spacing: 12) {
            IconTile(symbol: file.kind.symbol, color: color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    if file.paths.count > 1 { Text("\(file.paths.count)個に分割") }
                    Text(Paths.short(file.folder)).lineLimit(1).truncationMode(.middle)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            SafetyBadge(level: model.verdict(file.paths[0]).level)
                .help(model.verdict(file.paths[0]).reason)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 8) {
                    Text(ageText(file.modified)).font(.caption).foregroundStyle(.secondary)
                    Text(ByteFormat.string(file.size)).bold().monospacedDigit()
                }
                SizeBar(share: Double(file.size) / largest, color: color).frame(width: 130)
            }
            .frame(width: 150, alignment: .trailing)
        }
    }

    private func bar(_ chosen: [LargeFile]) -> some View {
        ActionBar {
            Text("\(chosen.count)件を選択中 / \(ByteFormat.string(total(chosen)))").font(.headline)
                .contentTransition(.numericText())
            Spacer()
            Button("選択を解除") { selection = [] }
            Button("かごに入れる") {
                model.add(paths: chosen.flatMap(\.paths))
                selection = []
            }
            Button("ゴミ箱に入れる") {
                let items = model.cartItems(chosen.flatMap(\.paths))
                guard !items.isEmpty else { return }
                Task { await model.remove(items, permanently: false) }
            }
            .buttonStyle(PillStyle(prominent: true))
        }
        .disabled(model.isBusy)
    }
}
