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
