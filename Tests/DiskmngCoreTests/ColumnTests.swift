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
