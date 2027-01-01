import DiskmngCore
import QuickLook
import SwiftUI

/// 走査で見つけた 50MB 以上のファイルを、場所に関係なく並べる
struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    /// 全フォルダを調べるので、画面とは別のスレッドで集める
    @State private var files: [Item]?
    @State private var search = ""
    @State private var oldOnly = false
    @State private var order = [KeyPathComparator(\Item.size, order: .reverse)]
    @State private var selection = Set<String>()
    @State private var preview: URL?

    private var shown: [Item] {
        let limit = Int64(Date().timeIntervalSince1970) - Cleanup.staleAge
        return (files ?? []).filter { file in
            (!oldOnly || file.modified < limit)
                && (search.isEmpty || Paths.display(file.path).localizedStandardContains(search))
        }.sorted(using: order)
    }

    var body: some View {
        let list = shown
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("名前や場所で絞り込む", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Toggle("半年以上変更がないものだけ", isOn: $oldOnly)
                Spacer()
                Text("\(list.count)件 / \(ByteFormat.string(list.reduce(0) { $0 + $1.size }))")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button("かごに入れる", systemImage: "basket") { model.add(paths: selection.sorted()) }
                    .disabled(selection.isEmpty)
            }
            .padding(12)
            if files == nil {
                ProgressView().frame(maxHeight: .infinity)
            } else if list.isEmpty {
                ContentUnavailableView("該当するファイルはありません", systemImage: "doc",
                                       description: Text("ホームの中の 50MB 以上のファイルが対象です。"))
                    .frame(maxHeight: .infinity)
            } else {
                table(list)
            }
        }
        .quickLookPreview($preview)
        .task(id: model.tree.map(ObjectIdentifier.init)) {
            guard let tree = model.tree else { return }
            let rules = model.rules
            let found = await Task.detached {
                Cleanup.largeFiles(tree, rules: rules) { FileManager.default.fileExists(atPath: $0) }
            }.value
            files = found
            selection.formIntersection(found.map(\.id))
        }
    }

    private func table(_ list: [Item]) -> some View {
        Table(list, selection: $selection, sortOrder: $order) {
            TableColumn("名前", value: \.name) { file in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Text(Paths.display((file.path as NSString).deletingLastPathComponent))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .width(min: 240, ideal: 420)
            TableColumn("サイズ", value: \.size) { Text(ByteFormat.string($0.size)).monospacedDigit() }.width(80)
            TableColumn("安全度") { SafetyBadge(level: model.verdict($0.path).level) }.width(100)
            TableColumn("更新日", value: \.modified) { Text(dateText($0.modified)) }.width(90)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            ItemMenu(paths: ids.sorted())
        } primaryAction: { ids in
            preview = ids.first.map { URL(fileURLWithPath: $0) }
        }
        .onKeyPress(.space) {
            guard let path = selection.first else { return .ignored }
            preview = URL(fileURLWithPath: path)
            return .handled
        }
    }
}
