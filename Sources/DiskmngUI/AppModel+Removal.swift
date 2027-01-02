import AppKit
import DiskmngCore
import SwiftUI

/// 消すために選んだ1か所
struct Chosen: Identifiable, Sendable, Equatable {
    var path: String
    var size: Int64
    var level: Safety
    var id: String { path }
}

struct RemovalProgress {
    enum Kind { case trash, delete, empty, restore }
    var kind: Kind
    var done = 0
    /// 0 なら、数では進み具合を示せない
    var total = 0
}

/// 直前の削除。画面下に結果を出し、ゴミ箱に入れた場合は取り消せるようにする
struct Removal {
    var count: Int
    var size: Int64
    /// 完全に削除した時に、実際に増えた空き容量
    var freed: Int64?
    var trashed: [TrashedItem]
    /// 削除の前後の木。取り消した時に走査せずに戻す
    var before: DirNode?
    var after: DirNode?
}

/// 選んだものの削除と、取り消し。どの画面で選んでも同じ流れにする
extension AppModel {
    /// 今の画面で選んでいるもの。画面下の帯はこれだけを見る
    var chosen: [Chosen] { chosen(in: section) }

    func chosen(in section: Section) -> [Chosen] {
        switch section {
        case .overview:
            (candidates ?? []).flatMap { candidate in
                candidate.places.filter { picked.contains($0.path) }
                    .map { Chosen(path: $0.path, size: $0.size, level: candidate.level) }
            }
        case .disk: chosen(selection.sorted())
        case .files:
            // 絞り込みで見えなくなったものは、消す対象にしない
            visibleFiles.filter { fileSelection.contains($0.id) }.flatMap { file in
                file.paths.enumerated().map { index, path in
                    // 分割されたファイルの大きさは、合計を先頭に持たせる
                    Chosen(path: path, size: index == 0 ? file.size : 0, level: verdict(path).level)
                }
            }
        case .apps: library.chosen.map { Chosen(path: $0.path, size: $0.size, level: .caution) }
        case .growth, .settings: []
        }
    }

    private func chosen(_ paths: [String]) -> [Chosen] {
        paths.compactMap { path in
            guard let item = item(at: path), item.kind != .rest else { return nil }
            let level = verdict(path).level
            return level == .protected ? nil : Chosen(path: path, size: item.size, level: level)
        }
    }

    func clearChoice() {
        switch section {
        case .overview: picked = []
        case .disk: selection = []
        case .files: fileSelection = []
        case .apps: library.checked = []
        case .growth, .settings: break
        }
    }

    /// 右クリックからの削除。取り消せるように、必ずゴミ箱へ入れる
    func moveToTrash(_ paths: [String]) {
        let targets = chosen(paths)
        guard !targets.isEmpty else {
            message = "削除できません\n" + (paths.first.map { verdict($0).reason } ?? "")
            return
        }
        Task { await remove(targets, permanently: false) }
    }

    func remove(_ targets: [Chosen], permanently: Bool) async {
        if section == .apps, let app = library.runningApp {
            message = "\(app.name) を終了してから削除してください"
            return
        }
        let tree = tree
        await run(permanently: permanently, count: targets.count) {
            targets.compactMap { target in
                // 作り直されるものは使うたびに中身が変わるので、変化を確かめない
                let expected = target.level == .regenerable ? nil : tree?.node(at: target.path).map(Contents.init)
                return CartItem(path: target.path, size: target.size, expected: expected)
            }
        }
    }

    func removeChanged() async {
        guard let changed else { return }
        self.changed = nil
        await run(permanently: changed.permanently, count: changed.items.count) {
            changed.items.map { item in
                var item = item
                item.expected = nil
                return item
            }
        }
    }

    /// 確認も削除もディスクを読むので、すべて裏で行う
    private func run(permanently: Bool, count: Int, items: @escaping @Sendable () -> [CartItem]) async {
        guard !isBusy else { return }
        removing = RemovalProgress(kind: permanently ? .delete : .trash, total: count)
        defer { removing = nil }
        let trash = Trash(rules: rules, store: store, tree: tree), before = tree
        let (result, after) = await Task.detached {
            let result = trash.remove(items(), permanently: permanently) { done in
                Task { @MainActor in self.removing?.done = done }
            }
            // 走査し直さずに、消した分だけを画面に反映する
            let after = result.removed.isEmpty ? nil : before?.pruned(result.removed.map { ($0.path, $0.size) })
            return (result, after)
        }.value
        let removed = Set(result.removed.map(\.path))
        if !removed.isEmpty {
            selection.subtract(removed)
            fileSelection.subtract(removed)
            picked.subtract(removed)
            withAnimation(soft()) {
                // 集め直すのを待たずに、消したものをすぐに一覧から外す
                largeFiles?.removeAll { removed.isSuperset(of: $0.paths) }
                candidates = candidates?.compactMap { candidate in
                    var candidate = candidate
                    candidate.places.removeAll { removed.contains($0.path) }
                    return candidate.places.isEmpty ? nil : candidate
                }
                library.forgetMissing()
            }
            if let after, tree === before {
                show(after)
                Task { await prepareScreens() }
            }
            emptied = nil
            discard(lastRemoval?.before)
            lastRemoval = Removal(count: removed.count, size: result.removed.reduce(0) { $0 + $1.size },
                                  freed: permanently ? result.freed : nil, trashed: result.trashed,
                                  before: before, after: after)
            noticeCount += 1
        }

        var lines = result.failed.prefix(5).map { "\(Paths.short($0.item.path)): \($0.reason)" }
        if result.failed.count > 5 { lines.append("ほか\(result.failed.count - 5)件") }
        if !lines.isEmpty { lines.insert("削除できなかったものがあります", at: 0) }
        lines += result.runningAgents.map { "ジョブ \($0) は停止できませんでした" }
        if !lines.isEmpty { message = lines.joined(separator: "\n") }
        if !result.changed.isEmpty { changed = (result.changed, permanently) }
        await measureTrash()
    }

    /// 直前にゴミ箱へ入れたものを、元の場所に戻す
    func undoRemoval() async {
        guard let removal = lastRemoval, !removal.trashed.isEmpty, !isBusy else { return }
        lastRemoval = nil
        removing = RemovalProgress(kind: .restore)
        defer { removing = nil }
        let trash = Trash(rules: rules, store: store)
        let (failed, restored) = await Task.detached {
            let failed = trash.restore(removal.trashed)
            let still = failed.map { (path: $0.item.item.path, size: $0.item.item.size) }
            return (failed, still.isEmpty ? removal.before : removal.before?.pruned(still))
        }.value
        if let restored, tree === removal.after {
            show(restored)
            Task { await prepareScreens() }
        }
        library.reload()
        if !failed.isEmpty {
            message = "元に戻せなかった項目があります。ゴミ箱に残っています\n"
                + failed.prefix(5).map { "\($0.item.item.path): \($0.reason)" }.joined(separator: "\n")
        }
        await measureTrash()
    }

    func dismissRemoval() {
        lastRemoval = nil
        emptied = nil
    }

    // MARK: - ゴミ箱

    func measureTrash() async {
        trashSize = await Task.detached { TrashBin().size() }.value
        volume = tree.flatMap { VolumeInfo(path: $0.path) }
    }

    func emptyTrash() async {
        guard !isBusy else { return }
        removing = RemovalProgress(kind: .empty)
        defer { removing = nil }
        // 中身がなくなると取り消せない
        lastRemoval = nil
        let before = tree, free = volume?.free ?? 0, bin = TrashBin()
        let (failed, after) = await Task.detached {
            let failed = bin.empty()
            let node = before?.node(at: bin.path) ?? before?.node(at: Paths.dataVolume + bin.path)
            guard let failed, let node else { return (failed, nil as DirNode?) }
            let gone = node.children.map { (name: $0.name, size: $0.size) }
                + node.bigFiles.map { (name: $0.name, size: $0.size) }
            let base = node.path + "/"
            return (failed, before?.pruned(gone.filter { !failed.contains($0.name) }.map { (base + $0.name, $0.size) }))
        }.value
        if let after, tree === before {
            show(after)
            Task { await prepareScreens() }
        }
        await measureTrash()
        if let failed {
            let freed = max(0, (volume?.free ?? 0) - free)
            emptied = freed
            noticeCount += 1
            if !failed.isEmpty {
                message = "\(failed.count)項目を消せませんでした: " + failed.prefix(5).joined(separator: "、")
            }
        } else {
            message = "ゴミ箱の中を読めません。Finder で空にしてください"
        }
    }
}
