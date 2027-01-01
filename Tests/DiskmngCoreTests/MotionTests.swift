import Testing
@testable import DiskmngCore

@Test func capacityMovesOnlyWhenVisible() {
    let old = CapacityLook(total: 1_000_000, free: 400_000, easy: 50_000, caution: 20_000)
    var new = old
    #expect(!new.moved(from: old))
    new.free -= 4_000
    #expect(!new.moved(from: old), "0.5% 未満の揺れでは動かさない")
    new.free -= 1_000
    #expect(new.moved(from: old))
    new = old
    new.easy = 0
    #expect(new.moved(from: old))
}

@Test func changedItemCountIsMovement() {
    #expect(Motion.moved([1], [1, 2], whole: 100))
    #expect(!Motion.moved([0, 0], [0, 0], whole: 0))
}

@Test func appSizeIgnoresSmallDrift() {
    #expect(!Motion.sizeMoved(1_000_000, 9_000_000), "10MB 未満")
    #expect(!Motion.sizeMoved(10_000_000_000, 10_100_000_000), "2% 未満")
    #expect(Motion.sizeMoved(10_000_000_000, 10_300_000_000))
    #expect(Motion.sizeMoved(2_000_000_000, 500_000_000))
}
