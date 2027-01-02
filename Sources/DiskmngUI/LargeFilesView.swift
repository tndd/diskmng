import DiskmngCore
import QuickLook
import SwiftUI

extension FileKind {
    var symbol: String {
        switch self {
        case .model: "brain"
        case .disk: "externaldrive"
        case .video: "film"
        case .archive: "archivebox"
        case .media: "photo"
        case .other: "doc"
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

/// 「大きなファイル」の並べ替えと絞り込み
struct FileFilter: Equatable {
    enum Order: String, CaseIterable { case size = "大きい順", old = "古い順", name = "名前順" }
    var search = ""
    var oldOnly = false
    var kind: FileKind?
    var order = Order.size
}

extension AppModel {
    /// 種類で絞る前の一覧。種類ごとの合計にも使う
    var matchedFiles: [LargeFile] {
        let limit = Int64(Date().timeIntervalSince1970) - Cleanup.staleAge, search = fileFilter.search
        return (largeFiles ?? []).filter { file in
            (!fileFilter.oldOnly || file.modified < limit) && (search.isEmpty || file.title.localizedStandardContains(search)
                || Paths.display(file.paths[0]).localizedStandardContains(search))
        }
    }

    /// 画面に出ている一覧
    var visibleFiles: [LargeFile] {
        let list = matchedFiles.filter { fileFilter.kind == nil || $0.kind == fileFilter.kind }
        return switch fileFilter.order {
        case .size: list
        case .old: list.sorted { $0.modified < $1.modified }
        case .name: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

/// 走査で見つけた 50MB 以上のファイルを、場所に関係なく並べる
struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var preview: URL?

    private func total(_ list: [LargeFile]) -> Int64 { list.reduce(0) { $0 + $1.size } }

    var body: some View {
        @Bindable var model = model
        let list = model.visibleFiles
        let largest = Double(list.map(\.size).max() ?? 1)
        VStack(spacing: 0) {
            header(model.matchedFiles)
            if model.largeFiles == nil {
                GhostRows().padding(.horizontal, 16).frame(maxHeight: .infinity, alignment: .top)
            } else if list.isEmpty {
                EmptyNote(symbol: "sparkles", title: "該当するファイルはありません")
            } else {
                CardList(items: list, selection: $model.fileSelection,
                         preview: { preview = URL(fileURLWithPath: $0.paths[0]) },
                         paths: \.paths) { row($0, largest: largest) }
            }
        }
        .quickLookPreview($preview)
    }

    private func header(_ matched: [LargeFile]) -> some View {
        let groups = FileKind.allCases.map { kind in (kind, total(matched.filter { $0.kind == kind })) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        let all = total(matched), kind = model.fileFilter.kind
        @Bindable var model = model
        return VStack(spacing: 0) {
        HeaderRow(section: .files) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if model.largeFiles == nil {
                    Text("大きなファイルを集めています").font(.title3.bold()).foregroundStyle(.secondary)
                } else {
                    Text(ByteFormat.string(all)).font(.title2.bold()).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("\(matched.count)件の大きなファイル").foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer()
            PillPicker(selection: $model.fileFilter.order, options: FileFilter.Order.allCases.map { ($0, $0.rawValue) })
        }
        VStack(alignment: .leading, spacing: 14) {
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
                            model.fileFilter.kind = kind == group.0 ? nil : group.0
                        }
                    }
                }
                .padding(1)
            }
            HStack(spacing: 10) {
                SearchField(prompt: "名前や場所で探す", text: $model.fileFilter.search).frame(maxWidth: 300)
                FilterChip(title: "半年以上変更なし", on: model.fileFilter.oldOnly) { model.fileFilter.oldOnly.toggle() }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 16)
        }
        .animation(.snappy, value: model.fileFilter.kind)
        .animation(.snappy, value: model.fileFilter.oldOnly)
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

}
