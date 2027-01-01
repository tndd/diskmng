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

@Test func splitFilesBecomeOneRow() {
    func item(_ path: String, _ size: Int64) -> Item {
        Item(id: path, path: path, name: (path as NSString).lastPathComponent, size: size, modified: 1, kind: .file)
    }
    let items = [item("/m/Foo/model-00001-of-00003.safetensors", 50), item("/m/Foo/model-00002-of-00003.safetensors", 40),
                 item("/m/Bar/model-00001-of-00003.safetensors", 30), item("/v/a.mov", 60)]
    let rows = LargeFile.group(items) { path in
        // 3つ目は小さくて一覧に入らなかったもの。Bar の残りは存在しない
        ["/m/Foo/model-00002-of-00003.safetensors": 40, "/m/Foo/model-00003-of-00003.safetensors": 1][path]
    }
    #expect(rows.map(\.title) == ["Foo", "a.mov", "Bar"])
    #expect(rows.map(\.size) == [91, 60, 30])
    #expect(rows[0].paths.count == 3)
    #expect(rows.map(\.kind) == [.model, .video, .model])
    #expect(FileKind(name: "data.img.raw") == .disk)
}

@Test func progressBreaksDownShallowFolders() throws {
    let box = try Sandbox()
    try box.file("a/b/c/d/deep", bytes: 100_000)
    try box.file("a/top", bytes: 50_000)
    let scanner = try #require(DiskScanner(root: box.path))
    let tree = DirNode(name: box.path)
    scanner.scan(tree)
    let progress = scanner.progress
    #expect(progress.isWhole)
    #expect(progress.buckets.map(\.name) == ["a", "b", "c"])
    #expect(progress.buckets.map(\.parent) == [nil, 0, 1])
    #expect(progress.buckets.reduce(0) { $0 + $1.size } == tree.size)
    // 一部の読み直しでは、全体の走査として扱わない
    let part = try #require(DiskScanner(root: box.path))
    part.scan(try #require(tree.child(named: "a")))
    #expect(!part.progress.isWhole)
}

@Test func growthIsGroupedByKindAndProject() {
    func kind(_ path: String) -> GrowthCategory { .of(path, rules: fakeRules) }
    #expect(kind("/Users/x/.android/avd/P.avd/snapshots/default_boot") == .emulator)
    #expect(kind(Paths.dataVolume + "/Users/x/repo/app/.build/debug") == .build)
    #expect(kind("/Users/x/.lmstudio/models/a") == .model)
    #expect(kind("/Users/x/Library/Caches/a") == .cache)
    #expect(kind("/Users/x/Library/Application Support/a") == .app)
    #expect(kind("/Users/x/Movies/a") == .personal)
    #expect(kind("/Users/x/.codex/a") == .other)

    let places = GrowthPlace.group([("/Users/x/repo/app/.build/debug", 300), ("/Users/x/Movies/trip", 500),
                                    ("/Users/x/repo/app/.build/release", 400)], rules: fakeRules)
    #expect(places.map(\.label) == ["app", "trip"])
    #expect(places.map(\.amount) == [700, 500])
    #expect(places[0].paths.first == "/Users/x/repo/app/.build/release")
}

@Test func labelsNameTheProject() {
    #expect(Paths.label("/Users/x/repo/app/.build/debug") == "app")
    #expect(Paths.label("/Users/x/.android/avd/P.avd/snapshots/default_boot") == "P.avd")
    #expect(Paths.label("/Users/x/cache/5") == "5", "利用者の名前までは遡らない")
    #expect(Paths.label(Paths.dataVolume + "/private/var/folders") == "folders")
    #expect(Paths.label("/") == "/")
}
