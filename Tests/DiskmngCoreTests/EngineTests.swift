import Foundation
import Testing
@testable import DiskmngCore

/// 一時フォルダを作り、終了時に消す
struct Sandbox: ~Copyable {
    let url: URL
    var path: String { url.path }

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("diskmng-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // FSEvents のパスと揃えるため、/var を /private/var に直す
        url = URL(fileURLWithPath: String(cString: realpath(base.path, nil)!))
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ relative: String, bytes: Int) throws -> String {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xA5, count: bytes).write(to: target)
        return target.path
    }
}

func scan(_ path: String) -> DirNode {
    let tree = DirNode(name: path)
    DiskScanner(root: path)!.scan(tree)
    return tree
}

func allocated(_ path: String) -> Int64 {
    var st = stat()
    lstat(path, &st)
    return Int64(st.st_blocks) * 512
}

@Test func scanMatchesAllocatedSizes() throws {
    let box = try Sandbox()
    let a = try box.file("a.bin", bytes: 100_000)
    let b = try box.file("sub/deep/b.bin", bytes: 300_000)
    let tree = scan(box.path)
    #expect(tree.size == allocated(a) + allocated(b))
    #expect(tree.files == 2)
    #expect(tree.node(at: box.path + "/sub/deep")?.size == allocated(b))
}

@Test func hardLinksSymlinksAndSparseFiles() throws {
    let box = try Sandbox()
    let a = try box.file("a.bin", bytes: 200_000)
    try FileManager.default.linkItem(atPath: a, toPath: box.path + "/hard")
    try FileManager.default.createSymbolicLink(atPath: box.path + "/sym", withDestinationPath: a)
    let sparse = box.path + "/sparse"
    FileManager.default.createFile(atPath: sparse, contents: nil)
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: sparse))
    try handle.truncate(atOffset: 500_000_000)
    try handle.close()

    let tree = scan(box.path)
    #expect(tree.size < 400_000, "ハードリンクは1回、疎なファイルは割り当て分だけ")
    #expect(tree.size >= allocated(a))
}

@Test func unreadableFolderIsCounted() throws {
    let box = try Sandbox()
    try box.file("locked/a", bytes: 10)
    let locked = box.path + "/locked"
    chmod(locked, 0)
    defer { chmod(locked, 0o755) }
    #expect(scan(box.path).unreadableCount == 1)
}

@Test func treeSurvivesStore() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("x/y/big.bin", bytes: 1_000)
    let engine = Engine(store: try Store(directory: data.url))
    let first = try #require(try engine.refresh(root: box.path, previous: nil))
    let loaded = try #require(engine.previous(root: box.path))
    #expect(loaded.size == first.tree.size)
    #expect(loaded.files == 1)
    #expect(loaded.node(at: box.path + "/x/y") != nil)
}

@Test func incrementalMatchesFullScan() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    try box.file("keep/a", bytes: 50_000)
    try box.file("gone/b", bytes: 70_000)
    try box.file("grow/c", bytes: 10_000)
    // 作成のイベントが履歴に入ってから基準を取る
    Thread.sleep(forTimeInterval: 1.5)
    let engine = Engine(store: try Store(directory: data.url))
    let first = try #require(try engine.refresh(root: box.path, previous: nil))

    try FileManager.default.removeItem(atPath: box.path + "/gone")
    try box.file("grow/c2", bytes: 900_000)
    try box.file("new/deeper/d", bytes: 400_000)
    Thread.sleep(forTimeInterval: 1.5)

    let second = try #require(try engine.refresh(root: box.path, previous: first.tree))
    let full = scan(box.path)
    guard case .incremental = second.mode else {
        Issue.record("差分更新にならなかった")
        return
    }
    #expect(second.tree.size == full.size)
    #expect(second.tree.files == full.files)
    #expect(second.tree.node(at: box.path + "/gone") == nil)
    #expect(second.tree.node(at: box.path + "/new/deeper") != nil)
}

@Test func incrementalCountsHardLinksOnce() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    let original = try box.file("one/a", bytes: 500_000)
    try box.file("two/seed", bytes: 1_000)
    Thread.sleep(forTimeInterval: 1.5)
    let engine = Engine(store: try Store(directory: data.url))
    let first = try #require(try engine.refresh(root: box.path, previous: nil))

    // 変化するのは two だけ。one は読み直さない
    try FileManager.default.linkItem(atPath: original, toPath: box.path + "/two/b")
    Thread.sleep(forTimeInterval: 1.5)
    let second = try #require(try engine.refresh(root: box.path, previous: first.tree))
    #expect(second.tree.size == first.tree.size)
    #expect(second.tree.size == scan(box.path).size)
    #expect(engine.previous(root: box.path)?.size == second.tree.size)

    // 数えていた側を消しても、残った側で数える
    try FileManager.default.removeItem(atPath: original)
    Thread.sleep(forTimeInterval: 1.5)
    let third = try #require(try engine.refresh(root: box.path, previous: second.tree))
    #expect(third.tree.size == scan(box.path).size)
    #expect(third.tree.size > 500_000)
}
