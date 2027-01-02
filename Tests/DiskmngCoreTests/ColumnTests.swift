import Testing
@testable import DiskmngCore

@Test func historyReturnsToPreviousPlace() {
    var history = PlaceHistory()
    let a = Place(folder: "/a"), b = Place(folder: "/a", columns: ["/a/b"])
    history.leave(a, for: b)
    history.leave(b, for: b)
    #expect(history.past == [a])
    #expect(history.back(from: b, exists: { _ in true }) == a)
    #expect(history.back(from: a, exists: { _ in true }) == nil)
}

@Test func historySkipsRemovedFolders() {
    var history = PlaceHistory()
    let first = Place(folder: "/a")
    let second = Place(folder: "/a", columns: ["/a/b", "/a/b/c"])
    let gone = Place(folder: "/x")
    history.leave(first, for: second)
    history.leave(second, for: gone)
    history.leave(gone, for: Place(folder: "/now"))
    let exists: (String) -> Bool = { $0 != "/x" && $0 != "/a/b/c" }
    let back = history.back(from: Place(folder: "/now"), exists: exists)
    #expect(back == Place(folder: "/a", columns: ["/a/b"]))
    // 列が減って今の場所と同じになるものは飛ばす
    #expect(history.back(from: first, exists: exists) == nil)
}

@Test func rowHeightsStayWithinBounds() {
    let shares = ColumnMetrics.shares([200, 100, 0])
    #expect(shares == [1, 0.5, 0])
    #expect(shares.map(ColumnMetrics.height) == [84, 56, 28])
    #expect(ColumnMetrics.shares([0, 0]) == [0, 0])
}

@Test func shadeFollowsSizeRankWithinColor() {
    #expect(ColumnMetrics.ranks(colors: [1, 2, 1, 1], sizes: [5, 9, 50, 20]) == [2, 0, 0, 1])
    #expect(ColumnMetrics.shade(rank: 0) == 1)
    #expect(ColumnMetrics.shade(rank: 20) == 0.4)
}

@Test func columnsStayInParentChildOrder() {
    #expect(Place.linked(["/Users", "/Users/x"], from: "/") == ["/Users", "/Users/x"])
    #expect(Place.linked(["/Users/x"], from: "/Users/x") == [])
    #expect(Place.linked(["/Users", "/Users", "/Users/x"], from: "/") == ["/Users"])
    #expect(Place.linked(["/Library"], from: "/Users") == [])
}

@Test func historyIgnoresColumnsInDiagrams() {
    var history = PlaceHistory()
    let top = Place(folder: "/a"), opened = Place(folder: "/b", columns: ["/b/c"]), now = Place(folder: "/b")
    history.leave(top, for: now)
    history.leave(opened, for: now)
    #expect(history.canGoBack(from: now, ignoringColumns: false))
    #expect(history.back(from: now, ignoringColumns: true, exists: { _ in true }) == top)
    history.leave(opened, for: now)
    #expect(!history.canGoBack(from: now, ignoringColumns: true))
}

@Test func historyForgetsRemovedFolders() {
    var history = PlaceHistory()
    history.leave(Place(folder: "/gone"), for: Place(folder: "/a"))
    history.leave(Place(folder: "/a", columns: ["/a/b", "/a/b/gone"]), for: Place(folder: "/a"))
    history.prune { !$0.hasSuffix("gone") }
    #expect(history.past == [Place(folder: "/a", columns: ["/a/b"])])
}

@Test func overflowingItemsAreSummarized() {
    let items = (0..<5).map { Item(id: "/f/\($0)", path: "/f/\($0)", name: "\($0)", size: Int64(10 - $0),
                                   modified: 0, kind: .file) }
    #expect(Items.limited(items, in: "/f", to: 5).count == 5)
    let limited = Items.limited(items, in: "/f", to: 3)
    #expect(limited.count == 4 && limited.last?.kind == .rest && limited.last?.size == 13)
    #expect(Items.summarized(by: limited.last?.id ?? "") == "/f")
    #expect(Items.summarized(by: "/f/1") == nil)
    #expect(Items.limited(items, in: "/", to: 3).last.flatMap { Items.summarized(by: $0.id) } == "/")
}
