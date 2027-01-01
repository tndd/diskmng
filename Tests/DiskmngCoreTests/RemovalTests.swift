import Foundation
import Testing
@testable import DiskmngCore

@Test func pruneMatchesFreshScan() throws {
    let box = try Sandbox()
    let file = try box.file("a/small", bytes: 30_000)
    try box.file("a/keep", bytes: 20_000)
    try box.file("b/c/deep", bytes: 50_000)
    let original = try box.file("links/one", bytes: 40_000)
    try FileManager.default.linkItem(atPath: original, toPath: box.path + "/links/two")
    let before = scan(box.path)

    let removed = [(path: file, size: allocated(file)), (path: box.path + "/b/c", size: Int64(0)),
                   (path: original, size: Int64(0)), (path: box.path + "/none/x", size: Int64(5))]
    for item in removed.prefix(3) { try FileManager.default.removeItem(atPath: item.path) }

    let pruned = before.pruned(removed)
    let fresh = scan(box.path)
    #expect(pruned.size == fresh.size)
    #expect(pruned.files == fresh.files)
    #expect(pruned.node(at: box.path + "/b/c") == nil)
    #expect(before.node(at: box.path + "/b/c") != nil, "元の木は変えない")
}

@Test func pruneAcceptsDisplayPathsOnDataVolume() {
    let tree = DirNode(name: Paths.dataVolume)
    let apps = DirNode(name: "Applications", parent: tree), app = DirNode(name: "X.app", parent: apps)
    app.ownSize = 100
    tree.children = [apps]
    apps.children = [app]
    tree.aggregate()
    #expect(tree.pruned([(path: "/Applications/X.app", size: 100)]).size == 0)
}

@Test func previousLeavesOutWhatWasRemoved() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("junk/a", bytes: 60_000)
    try box.file("again/b", bytes: 60_000)
    try box.file("keep/c", bytes: 10_000)
    let store = try Store(directory: data.url)
    let engine = Engine(store: store)
    _ = try engine.refresh(root: box.path, previous: nil)
    #expect(engine.lastScan(root: box.path) != nil)

    let trash = Trash(rules: SafetyRules(home: box.path), store: store)
    let items = ["junk", "again"].compactMap { CartItem(path: box.path + "/" + $0, size: 60_000) }
    #expect(trash.remove(items, permanently: true).removed.count == 2)
    // 消した後に作り直されたものは残す
    try box.file("again/b", bytes: 60_000)

    let tree = try #require(engine.previous(root: box.path))
    #expect(tree.node(at: box.path + "/junk") == nil)
    #expect(tree.node(at: box.path + "/again") != nil)
    #expect(tree.node(at: box.path + "/keep") != nil)
}

@Test func restorePutsItemBackWithoutOverwriting() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    let store = try Store(directory: data.url)
    let trash = Trash(rules: SafetyRules(home: box.path), store: store)
    // 本物のゴミ箱は使わず、移した後の状態を作る
    func trashed(_ name: String) throws -> TrashedItem {
        let path = try box.file(name, bytes: 1_000)
        let item = try #require(CartItem(path: path, size: 1_000))
        let bin = box.url.appendingPathComponent("bin-" + name)
        try FileManager.default.moveItem(atPath: path, toPath: bin.path)
        try store.recordRemoval(path: path, size: 1_000)
        return TrashedItem(item: item, location: bin)
    }
    let free = try trashed("free"), taken = try trashed("taken")
    try box.file("taken", bytes: 5)

    let failed = trash.restore([free, taken])
    #expect(failed.map(\.item) == [taken])
    #expect(FileManager.default.contents(atPath: free.item.path)?.count == 1_000)
    #expect(FileManager.default.contents(atPath: taken.item.path)?.count == 5, "上書きしない")
    #expect(try store.removals(since: .distantPast).map(\.path) == [taken.item.path])
}

@Test func trashBinMeasuresAndEmpties() throws {
    let box = try Sandbox()
    let outside = try box.file("outside", bytes: 10)
    try box.file("bin/folder/a", bytes: 100_000)
    try box.file("bin/b", bytes: 100_000)
    try FileManager.default.createSymbolicLink(atPath: box.path + "/bin/link", withDestinationPath: outside)
    let bin = TrashBin(path: box.path + "/bin")
    #expect(try #require(bin.size()) >= 200_000)
    #expect(bin.empty() == [])
    #expect(bin.size() == 0)
    #expect(FileManager.default.fileExists(atPath: outside), "リンク先は消さない")
    #expect(TrashBin(path: box.path + "/missing").size() == nil)
    #expect(TrashBin(path: box.path + "/missing").empty() == nil)
    #expect(bin.contains(Paths.dataVolume + box.path + "/bin/x"))
    #expect(!bin.contains(box.path + "/binary"))
}

@Test func largeFilesSkipBundlesTrashAndProtected() {
    let home = DirNode(name: "/Users/x")
    func add(_ path: String) {
        var node = home
        let parts = path.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            if let next = node.child(named: part) { node = next; continue }
            let next = DirNode(name: part, parent: node)
            node.children.append(next)
            node = next
        }
        node.bigFiles.append(BigFile(name: parts.last!, size: 60_000_000, modified: 1))
        node.ownSize += 60_000_000
    }
    ["Movies/a.mov", "Downloads/gone.zip", ".Trash/t", "Apps/X.app/Contents/bin", "Library/Keychains/k",
     "p/.git/objects/pack"].forEach(add)
    home.aggregate()
    let found = Cleanup.largeFiles(home, rules: fakeRules, trash: TrashBin(path: "/Users/x/.Trash"),
                                   exists: { !$0.hasSuffix("gone.zip") })
    #expect(found.map(\.name) == ["a.mov"])
}
