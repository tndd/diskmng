import Foundation
import Testing
@testable import DiskmngCore

let fakeRules = SafetyRules(home: "/Users/x", exists: { $0 == "/Users/x/p/package.json" })

@Test func safetyVerdicts() {
    func level(_ path: String) -> Safety { fakeRules.verdict(for: path).level }
    #expect(level("/System/Library") == .protected)
    #expect(level("/Users/x") == .protected)
    #expect(level("/Users/x/Library") == .protected)
    #expect(level("/Users/x/Library/Keychains/a") == .protected)
    #expect(level("/Users/x/Pictures/a.photoslibrary/b") == .protected)
    #expect(level("/Users/x/p/node_modules/dep") == .regenerable)
    #expect(level("/Users/x/q/node_modules") == .unknown, "package.json がなければ該当しない")
    #expect(level("/Users/x/Library/Caches/com.example.app") == .regenerable)
    #expect(level("/Users/x/Downloads/a.zip") == .caution)
    #expect(fakeRules.developerArtifact("/Users/x/p/node_modules") != nil)
    #expect(fakeRules.developerArtifact("/Users/x/p/node_modules/dep") == nil)
}

@Test func trashRefusesProtectedAndChanged() throws {
    let box = try Sandbox()
    try box.file("Library/Keychains/k", bytes: 10)
    try box.file("pics/a.photoslibrary/db", bytes: 10)
    let target = try box.file("junk/a", bytes: 10_000)
    let trash = Trash(rules: SafetyRules(home: box.path), store: nil)

    let keychain = try #require(CartItem(path: box.path + "/Library/Keychains/k", size: 10))
    let photos = try #require(CartItem(path: box.path + "/pics", size: 10))
    let stale = try #require(CartItem(path: target, size: 10_000))
    // 同じ名前で別の実体に置き換える
    try FileManager.default.moveItem(atPath: target, toPath: target + ".old")
    try box.file("junk/a", bytes: 5)

    let refused = trash.remove([keychain, photos, stale], permanently: true)
    #expect(refused.removed.isEmpty)
    #expect(refused.failed.count == 3)

    let junk = try #require(CartItem(path: box.path + "/junk", size: 10_000))
    #expect(trash.remove([junk], permanently: true).removed.count == 1)
    #expect(!FileManager.default.fileExists(atPath: box.path + "/junk"))
}

@Test func growthFindsCulprit() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("a/b/seed", bytes: 20_000_000)
    let store = try Store(directory: data.url)
    var snapshot = Snapshot(root: box.path, time: Date(timeIntervalSinceNow: -2 * 86_400), uuid: "u",
                            eventID: 1, used: 0, fullScanTime: Date())
    try store.save(scan(box.path), snapshot: snapshot)
    try box.file("a/b/more", bytes: 150_000_000)
    snapshot.time = Date()
    let tree = scan(box.path)
    try store.save(tree, snapshot: snapshot)

    let report = try Growth.report(tree: tree, store: store, rules: SafetyRules(home: box.path))
    #expect(report.items.map(\.path) == [box.path + "/a/b"])
    #expect((report.perDay(box.path + "/a/b") ?? 0) > 70_000_000)
}

@Test func thinningKeepsHistoryReadable() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("a", bytes: 20_000_000)
    let store = try Store(directory: data.url)
    let tree = scan(box.path)
    let now = Date()
    // 100日前の同じ週に2件
    let old = (now.timeIntervalSince1970 / 604_800).rounded(.down) * 604_800 - 15 * 604_800
    for time in [Date(timeIntervalSince1970: old + 100), Date(timeIntervalSince1970: old + 200), now] {
        try store.save(tree, snapshot: Snapshot(root: box.path, time: time, uuid: "u", eventID: 1,
                                                used: 0, fullScanTime: time))
    }
    try store.thin(root: box.path, now: now)
    #expect(try store.snapshots(root: box.path).count == 2)
    #expect(try store.sizes(root: box.path, at: nil)[box.path] == tree.size)
}

@Test func relatedFilesByConfidence() throws {
    let box = try Sandbox()
    for path in ["Library/Caches/com.example.tool/a", "Library/Application Support/Tool/a",
                 "Library/Group Containers/ABC.com.example.tool/a", "Library/Preferences/com.example.tool.plist",
                 "Library/Caches/org.gone.app/a", "Library/Caches/com.other.thing/a"] {
        try box.file(path, bytes: 10)
    }
    let catalog = AppCatalog(home: box.path, applicationFolders: [], libraries: [box.path + "/Library"])
    let app = AppInfo(path: "/x/Tool.app", name: "Tool", bundleID: "com.example.tool", size: 0)
    let found = catalog.relatedFiles(for: app)
    #expect(found.filter(\.preselected).count == 2)
    #expect(Set(found.map(\.confidence)) == [.exact, .name, .shared])

    let leftovers = catalog.leftovers(installed: ["com.other.main", "com.example.tool"])
    #expect(leftovers.map { ($0.path as NSString).lastPathComponent } == ["org.gone.app"])
}

@Test func treemapFillsAreaInProportion() {
    let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
    let values: [Double] = [6, 6, 4, 3, 2, 2, 1]
    let rects = Treemap.layout(values, in: bounds)
    for (value, rect) in zip(values, rects) {
        #expect(abs(rect.width * rect.height - value / 24 * 240_000) < 1)
        #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(rect))
    }
}

@Test func storeStaysWithinLimit() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    let store = try Store(directory: data.url)
    for index in 0..<50 { try box.file("folder\(index)/a", bytes: 10_000_000 / 1000) }
    let tree = scan(box.path)
    // 履歴が増えるように、大きさを変えながら何度も保存する
    for round in 0..<30 {
        for child in tree.children { child.ownSize = Int64(20_000_000 + round * 2_000_000) }
        tree.aggregate()
        try store.save(tree, snapshot: Snapshot(root: box.path, time: Date(), uuid: "u", eventID: 1,
                                                used: 0, fullScanTime: Date()))
    }
    let before = try store.usedBytes()
    store.sizeLimit = before / 2
    try store.thin(root: box.path)
    #expect(try store.usedBytes() <= before / 2)
    #expect(try !store.snapshots(root: box.path).isEmpty)
    #expect(try store.sizes(root: box.path, at: nil)[box.path] == tree.size, "最新の値は読める")
}

@Test func trashStopsWhenFolderChanged() throws {
    let box = try Sandbox()
    try box.file("junk/a", bytes: 10_000)
    let trash = Trash(rules: SafetyRules(home: box.path), store: nil)
    let node = scan(box.path + "/junk")
    var item = try #require(CartItem(path: box.path + "/junk", size: node.size, expected: Contents(node)))
    #expect(Contents.read(item.path) == Contents(node))

    try box.file("junk/deeper/new", bytes: 10)
    let stopped = trash.remove([item], permanently: true)
    #expect(stopped.removed.isEmpty)
    #expect(stopped.changed == [item])
    #expect(FileManager.default.fileExists(atPath: box.path + "/junk/a"))

    item.expected = nil
    #expect(trash.remove([item], permanently: true).removed.count == 1)
}

/// 実際の launchd を使う。ログインしていない環境では確認できないので飛ばす
@Test(.enabled(if: LaunchAgents.launchctl("print", "gui/\(getuid())")))
func removingAgentStopsJob() throws {
    let box = try Sandbox()
    let label = "io.github.tndd.diskmng.test.\(UUID().uuidString)"
    let path = box.path + "/LaunchAgents/\(label).plist"
    try FileManager.default.createDirectory(atPath: box.path + "/LaunchAgents", withIntermediateDirectories: true)
    let plist: NSDictionary = ["Label": label, "ProgramArguments": ["/bin/sleep", "60"], "RunAtLoad": true]
    try plist.write(to: URL(fileURLWithPath: path))
    let domain = "gui/\(getuid())"
    try #require(LaunchAgents.launchctl("bootstrap", domain, path))
    defer { _ = LaunchAgents.launchctl("bootout", "\(domain)/\(label)") }

    let item = try #require(CartItem(path: path, size: 1))
    let result = Trash(rules: SafetyRules(home: box.path), store: nil).remove([item], permanently: true)
    #expect(result.removed.count == 1)
    #expect(result.runningAgents.isEmpty)
    #expect(!LaunchAgents.launchctl("print", "\(domain)/\(label)"))
}

@Test func cleanupCandidates() throws {
    let box = try Sandbox()
    for path in ["Library/Caches/com.example.a/x", "Library/Caches/com.apple.b/x", "Downloads/old.zip",
                 "Downloads/new.zip", "p/node_modules/x", "Library/Developer/Xcode/DerivedData/x"] {
        try box.file(path, bytes: 10_000)
    }
    try box.file("p/package.json", bytes: 10)
    let old = Date(timeIntervalSinceNow: -400 * 86_400)
    for path in ["Downloads/old.zip", "p/package.json"] {
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: box.path + "/" + path)
    }
    let found = Cleanup.candidates(scan(box.path), rules: SafetyRules(home: box.path), minimum: 1)
    func names(_ id: String) -> [String] {
        found.first { $0.id == id }?.paths.map { ($0 as NSString).lastPathComponent } ?? []
    }
    #expect(names("caches") == ["com.example.a"])
    #expect(names("downloads") == ["old.zip"])
    #expect(names("stale:node_modules") == ["node_modules"])
    #expect(found.contains { $0.title == "Xcode の DerivedData" && $0.level == .regenerable })
}

@Test func diagramNavigation() {
    let items: [(id: String, depth: Int)] = [("a", 0), ("a1", 1), ("a2", 1), ("b", 0), ("b1", 1)]
    func move(_ move: DiagramNavigation.Move, _ from: String?) -> String? {
        DiagramNavigation.move(move, from: from, in: items)
    }
    #expect(move(.next, nil) == "a")
    #expect(move(.next, "a") == "b")
    #expect(move(.child, "a") == "a1")
    #expect(move(.next, "a1") == "a2")
    #expect(move(.next, "a2") == nil, "別の親の子へは移らない")
    #expect(move(.previous, "b1") == nil)
    #expect(move(.parent, "a2") == "a")
    #expect(move(.child, "b1") == nil)
}

@Test func folderColorsStayFixed() {
    func anchor(_ path: String, root: String) -> String {
        FolderColors.anchor(of: path, root: root, home: "/Users/x")
    }
    #expect(anchor("/Users/x/Library/Caches/a", root: "/Users/x") == "/Users/x/Library")
    #expect(anchor("/Users/x/Library/Caches/a", root: "/") == "/Users/x/Library", "対象が変わっても同じ")
    #expect(anchor("/Users/x", root: "/") == "/Users")
    #expect(anchor("/Applications/a.app", root: "/") == "/Applications")
    #expect(anchor("/Users/x/repo/dev/a", root: "/Users/x/repo") == "/Users/x/repo/dev")

    var colors: [String: Int] = [:]
    FolderColors.assign(["a", "b", "c"], to: &colors, count: 6)
    #expect(colors == ["a": 0, "b": 1, "c": 2])
    // 大きさの順位が入れ替わり、新しいフォルダが増えても、決まった色は変わらない
    FolderColors.assign(["d", "c", "a", "b"], to: &colors, count: 6)
    #expect(colors == ["a": 0, "b": 1, "c": 2, "d": 3])
}

private let toolRules = SafetyRules(home: "/Users/x", exists: {
    ["/Users/x/repo/app/.git", "/Users/x/.cache/tool/src/.git", "/Users/x/a/build.gradle.kts", "/Users/x/.git",
     "/Users/x/Library/WebKit/app/WebsiteDataStore/1/LocalStorage"].contains($0)
})

private func toolLevel(_ path: String) -> Safety { toolRules.verdict(for: path).level }

@Test func largeToolDataIsJudged() {
    // 消すと戻せないものは「要確認」
    for path in ["~/.lmstudio/models/a/b/m.gguf", "~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img.raw",
                 "~/.android/avd/p.avd", "~/Library/Android/sdk/system-images/android-35", "~/.android/debug.keystore", "~/.codex/worktrees/1/p",
                 "~/.codex/archived_sessions", "~/.gemini/antigravity/brain", "~/repo/app/.claude/worktrees/w",
                 "~/.gradle/gradle.properties", "~/.unknown-tool/data", "~/.Trash/old",
                 "~/Library/WebKit/app/WebsiteDataStore/1/LocalStorage"] {
        #expect(toolLevel("/Users/x" + path.dropFirst()) == .caution, "\(path)")
    }
    for path in ["~/Library/Android/sdk/ndk/28",
                 "~/.gradle/wrapper/dists", "~/Library/pnpm/store/v11", "~/.pub-cache/hosted", "~/.npm/_npx",
                 "~/a/.cxx/Debug", "~/Library/WebKit/app/WebsiteDataStore/1/NetworkCache"] {
        #expect(toolLevel("/Users/x" + path.dropFirst()) == .regenerable, "\(path)")
    }
    #expect(toolLevel("/private/tmp/x") == .caution)
    #expect(toolLevel("/Applications/A.app") == .caution)
    #expect(toolLevel("/private/var/vm/sleepimage") == .protected)
    #expect(toolLevel("/Users/x/other") == .unknown, "ホームの .git では全体を決めない")
}

@Test func gitFolderIsCautionExceptInsideCaches() {
    #expect(toolLevel("/Users/x/repo/app/Sources") == .caution)
    #expect(toolRules.verdict(for: "/Users/x/repo/app").reason.contains("Git"))
    #expect(toolLevel("/Users/x/.cache/tool/src/file") == .regenerable)
    #expect(toolRules.developerArtifact("/Users/x/.lmstudio/models")?.title == "LM Studio のモデル")
}
