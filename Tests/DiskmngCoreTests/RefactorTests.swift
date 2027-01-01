import Foundation
import Testing
@testable import DiskmngCore

@Test func pruningNewestFileUpdatesContents() throws {
    let box = try Sandbox()
    let old = try box.file("p/old", bytes: 10_000), new = try box.file("p/new", bytes: 10_000)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: old)
    let tree = scan(box.path)
    try FileManager.default.removeItem(atPath: new)
    let after = tree.pruned([(path: new, size: 10_000)])
    let folder = try #require(after.node(at: box.path + "/p"))
    #expect(Contents(folder) == Contents.read(box.path + "/p"))
    // 走査した後に書き換わったものは、変化として残す
    try box.file("p/later", bytes: 10)
    #expect(Contents(folder) != Contents.read(box.path + "/p"))
}

@Test func deepPhotoLibraryIsRefused() throws {
    let box = try Sandbox()
    let path = box.path + "/a"
    try box.file("a/b/c/d/e/X.photoslibrary/db", bytes: 10)
    let rules = SafetyRules(home: box.path)
    #expect(Trash(rules: rules, store: nil).refusal(path) != nil)
    #expect(Trash(rules: rules, store: nil, tree: scan(box.path)).refusal(path) != nil)
    // 走査した後に作られたものも見つける
    try box.file("z/b/c/d/a", bytes: 10)
    let tree = scan(box.path)
    try box.file("z/b/c/d/e/Y.photoslibrary/db", bytes: 10)
    #expect(Trash(rules: rules, store: nil, tree: tree).refusal(box.path + "/z") != nil)
}

@Test func movingToTrashIsNotGrowth() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("x/big", bytes: 150_000_000)
    try box.file("keep/f", bytes: 20_000_000)
    try box.file(".Trash/t", bytes: 11_000_000)
    let store = try Store(directory: data.url)
    func snapshot(_ days: Double) -> Snapshot {
        Snapshot(root: box.path, time: Date(timeIntervalSinceNow: days * 86_400), uuid: "u", eventID: 1, used: 0,
                 fullScanTime: Date())
    }
    try store.save(scan(box.path), snapshot: snapshot(-2))
    let before = allocated(box.path + "/x/big")
    try FileManager.default.moveItem(atPath: box.path + "/x/big", toPath: box.path + "/.Trash/big")
    try store.recordRemoval(path: box.path + "/x/big", size: before)
    let tree = scan(box.path), rules = SafetyRules(home: box.path)
    try store.save(tree, snapshot: snapshot(0))
    let bin = TrashBin(path: box.path + "/.Trash")
    let moved = try Growth.report(tree: tree, store: store, rules: rules, trash: bin)
    #expect(moved.deltas[box.path] == 0)
    #expect(moved.items.isEmpty)

    // 空にした後も、増減は 0 のまま
    _ = bin.empty()
    let emptied = scan(box.path)
    try store.save(emptied, snapshot: snapshot(0))
    let report = try Growth.report(tree: emptied, store: store, rules: rules, trash: bin)
    #expect(abs(report.deltas[box.path] ?? .max) <= 12_000_000, "元からゴミ箱にあった分だけ")
}

@Test func shortIntervalsGiveNoDailyRate() throws {
    let data = try Sandbox()
    let store = try Store(directory: data.url)
    func save(_ hours: Double, _ size: Int64) throws -> DirNode {
        let tree = DirNode(name: "/r")
        tree.ownSize = size
        tree.aggregate()
        let time = Date(timeIntervalSinceNow: -hours * 3600)
        try store.save(tree, snapshot: Snapshot(root: "/r", time: time, uuid: "", eventID: 0, used: 0, fullScanTime: time))
        return tree
    }
    let giga: Int64 = 1_000_000_000
    _ = try save(3, giga)
    var tree = try save(0, 3 * giga)
    var report = try Growth.report(tree: tree, store: store, rules: fakeRules)
    #expect(report.deltas["/r"] == 2 * giga)
    #expect(report.perDay("/r") == nil)
    #expect(report.items.first?.perDay == Double(2 * giga))
    let note = try #require(ChangeNote(report, root: "/r", rules: fakeRules))
    #expect(note.change == 2 * giga)
    #expect(note.cause != nil && note.amount == 2 * giga)
    #expect(ChangeNote(GrowthReport(), root: "/r", rules: fakeRules) == nil, "比べる記録がない")

    // 1日以上前の記録があれば、それと比べる
    _ = try save(-1, 3 * giga)
    _ = try save(-27, 4 * giga)
    tree = try save(-28, 5 * giga)
    report = try Growth.report(tree: tree, store: store, rules: fakeRules)
    #expect(report.deltas["/r"] == 2 * giga)
    #expect(report.perDay("/r") != nil)
    let week = try Growth.report(tree: tree, store: store, rules: fakeRules, window: 7 * 86_400)
    #expect(week.deltas["/r"] == 4 * giga)
}

@Test func toolCacheIsJudgedOneByOne() throws {
    let box = try Sandbox()
    try box.file(".cache/uv/a", bytes: 20_000)
    try box.file(".cache/pkg/a", bytes: 10_000)
    try box.file(".cache/huggingface/hub/m", bytes: 30_000)
    let found = Cleanup.candidates(scan(box.path), rules: SafetyRules(home: box.path), minimum: 1)
    let tools = try #require(found.first { $0.id == "tools" })
    #expect(tools.group == .easy)
    #expect(tools.paths.map { ($0 as NSString).lastPathComponent } == ["uv", "pkg"], "大きい順")
    #expect(found.first { $0.title == "Hugging Face のモデル" }?.group == .caution)
}

@Test func activeProjectsAreSeparate() throws {
    let box = try Sandbox()
    try box.file("p/package.json", bytes: 10)
    try box.file("p/node_modules/x", bytes: 11_000_000)
    let found = Cleanup.candidates(scan(box.path), rules: SafetyRules(home: box.path), minimum: 1)
    #expect(found.map(\.group) == [.active])
    #expect(found.first?.level == .regenerable)
}

/// 差分だけの保存と、全部の保存が同じ結果になる
@Test func partialSaveMatchesFullSave() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    for index in 0..<5 { try box.file("d\(index)/in/a", bytes: 20_000 * (index + 1)) }
    let link = try box.file("links/one", bytes: 40_000)
    try FileManager.default.linkItem(atPath: link, toPath: box.path + "/links/two")
    let store = try Store(directory: data.url)
    func snapshot() -> Snapshot {
        Snapshot(root: box.path, time: Date(), uuid: "u", eventID: 1, used: 0, fullScanTime: Date())
    }
    func lines(_ tree: DirNode) -> [String] {
        var result: [String] = []
        tree.walkPaths { node, path in
            result.append("\(path) \(node.ownSize) \(node.ownFiles) \(node.size) \(node.inodes.sorted()) \(node.links.count)")
            return true
        }
        return result.sorted()
    }
    try store.save(scan(box.path), snapshot: snapshot())
    for round in 0..<3 {
        let tree = try #require(try store.loadTree(root: box.path)).copy()
        try FileManager.default.removeItem(atPath: box.path + "/d\(round)")
        try box.file("d4/in/new\(round)/deep/b", bytes: 70_000)
        try box.file("d3/in/a", bytes: 5_000 * (round + 1))
        let scanner = try #require(DiskScanner(root: box.path))
        let changed = ["", "/d4/in", "/d3/in"].map { Changes.Change(path: box.path + $0, recursive: false) }
        _ = Engine(store: store).apply(changed, to: tree, scanner: scanner)
        try store.save(tree, snapshot: snapshot(), incremental: true)
        let loaded = try #require(try store.loadTree(root: box.path))
        #expect(lines(loaded) == lines(scan(box.path)))
    }
    // 別の記録を元にした古い木なら、全部を書き直す
    let stale = try #require(try store.loadTree(root: box.path))
    try store.save(scan(box.path), snapshot: snapshot())
    try store.save(stale, snapshot: snapshot(), incremental: true)
    #expect(lines(try #require(try store.loadTree(root: box.path))) == lines(stale))
}

@Test func folderSearchFindsByName() {
    let root = DirNode(name: "/r")
    for (name, size) in [("Alpha", 3_000_000), ("beta", 9_000_000), ("alphabet", 5_000_000), ("alpha-small", 10)] {
        let node = DirNode(name: name, parent: root)
        node.ownSize = Int64(size)
        root.children.append(node)
    }
    root.aggregate()
    #expect(FolderSearch.find("ALPHA", in: root).map(\.path) == ["/r/alphabet", "/r/Alpha"])
    #expect(FolderSearch.find("", in: root).isEmpty)
}

@Test func appIsReadFromBundle() throws {
    let box = try Sandbox()
    let plist: NSDictionary = ["CFBundleIdentifier": "com.example.tool"]
    try box.file("Tool.app/Contents/x", bytes: 10)
    try plist.write(to: box.url.appendingPathComponent("Tool.app/Contents/Info.plist"))
    let app = AppCatalog(home: box.path).app(at: box.path + "/Tool.app")
    #expect(app?.name == "Tool")
    #expect(app?.bundleID == "com.example.tool")
    #expect(AppCatalog(home: box.path).app(at: box.path) == nil)
}
