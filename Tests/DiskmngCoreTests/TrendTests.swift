import Foundation
import Testing
@testable import DiskmngCore

private let utc = DayIndex(timeZone: TimeZone(secondsFromGMT: 0)!)

@Test func usageIsDailyAndEstimatedBeforeRecords() {
    let samples = [(time: utc.date(100).addingTimeInterval(3600), used: Int64(900)),
                   (time: utc.date(100).addingTimeInterval(7200), used: Int64(1000)),
                   (time: utc.date(103), used: Int64(1300))]
    let days = UsageDay.series(samples: samples, created: [100: 50, 99: 200, 98: 30, 102: 999], days: utc)
    #expect(days.map(\.id) == [98, 99, 100, 103])
    #expect(days.map(\.used) == [750, 950, 1000, 1300], "その日の最後の値と、後に作られた分を引いた推定")
    #expect(days.map(\.estimated) == [true, true, false, false])
    #expect(UsageDay.series(samples: [], created: [1: 1], days: utc).isEmpty)
}

@Test func dayIndexFollowsTimeZone() {
    let tokyo = DayIndex(timeZone: TimeZone(secondsFromGMT: 9 * 3600)!)
    let midnight = tokyo.date(20_000)
    #expect(tokyo.index(midnight) == 20_000)
    #expect(tokyo.index(midnight.addingTimeInterval(-1)) == 19_999)
}

@Test func createdBytesSurviveStore() throws {
    let box = try Sandbox()
    let data = try Sandbox()
    let file = try box.file("a/b", bytes: 100_000)
    let engine = Engine(store: try Store(directory: data.url))
    let first = try #require(try engine.refresh(root: box.path, previous: nil))
    let today = DayIndex().index(Date())
    #expect(first.tree.createdByDay() == [today: allocated(file)])
    #expect(engine.previous(root: box.path)?.createdByDay() == [today: allocated(file)])
}

@Test func usageRecordsAreThinned() throws {
    let data = try Sandbox()
    let store = try Store(directory: data.url)
    let now = Date(timeIntervalSince1970: 86_400 * 20_000)
    for hour in [-24 * 10, -24 * 10 + 1, -24 * 9, -2, -1] {
        try store.recordUsage(Int64(1000 + hour), time: now.addingTimeInterval(Double(hour) * 3600))
    }
    try store.recordUsage(1, time: now)
    let expected: [Int64] = [1000 - 239, 1000 - 216, 998, 999, 1]
    #expect(try store.usage().map(\.used) == expected)
}

private func folder(_ name: String, in parent: DirNode?, files: [(String, Int64)] = []) -> DirNode {
    let node = DirNode(name: name, parent: parent)
    parent?.children.append(node)
    node.bigFiles = files.map { BigFile(name: $0.0, size: $0.1, modified: 1) }
    node.ownSize = files.reduce(0) { $0 + $1.1 }
    return node
}

@Test func holdingsSplitIntoMeaningfulParts() {
    let giga: Int64 = 1_000_000_000
    let home = folder("/Users/x", in: nil)
    _ = folder("Movies", in: home, files: [("a.mov", 5 * giga), ("b.mov", 3 * giga)])
    let avd = folder("P.avd", in: folder("avd", in: folder(".android", in: home)), files: [("u.img", 4 * giga)])
    _ = folder("snapshots", in: avd, files: [("ram", 6 * giga)])
    _ = folder("M", in: folder("models", in: home), files: [("m-00001-of-00002.gguf", 2 * giga), ("m-00002-of-00002.gguf", giga)])
    home.aggregate()
    let found = Holding.pick(home, rules: fakeRules)
    #expect(found.map(\.title) == ["P.avd", "a.mov", "b.mov", "M"])
    #expect(found.reduce(0) { $0 + $1.size } == home.size, "重ならず、漏れない")
}

@Test func holdingsCompareWithRecords() throws {
    let data = try Sandbox()
    let store = try Store(directory: data.url)
    func save(_ hoursAgo: Double, _ a: Int64, _ files: [(String, Int64)]) throws -> DirNode {
        let root = folder("/r", in: nil, files: files)
        _ = folder("a", in: root).ownSize = a
        root.aggregate()
        let time = Date(timeIntervalSinceNow: -hoursAgo * 3600)
        try store.save(root, snapshot: Snapshot(root: "/r", time: time, uuid: "", eventID: 0, used: 0, fullScanTime: time))
        return root
    }
    let mega: Int64 = 1_000_000
    _ = try save(5, 400 * mega, [("f", 500 * mega)])
    _ = try save(3, 600 * mega, [("f", 500 * mega)])
    let now = try save(1, 300 * mega, [("f", 750 * mega)])
    let holdings = [Holding(path: "/r/a", title: "a", size: now.children[0].size, modified: .max, isFile: false),
                    Holding(path: "/r/f", title: "f", size: 750 * mega, modified: .max, isFile: true),
                    Holding(path: "/r/old", title: "old", size: 9, modified: 1, isFile: true)]
    let result = try Holding.compare(holdings, store: store, root: "/r")
    #expect(result.holdings.map(\.change) == [-100 * mega, 250 * mega, 0])
    #expect(result.holdings[1].ratio == 0.5)
    #expect(result.holdings[0].history.map(\.size) == [400, 400, 600, 300, 300].map { $0 * mega })
    #expect(result.since != nil)
}
