import CoreGraphics
import Testing
@testable import DiskmngCore

@Suite struct SunburstLabelTests {
    /// 3時の位置の扇形は、横書きの長さが輪の幅で決まる
    @Test func sideArcIsLimitedByRingWidth() {
        func fits(_ width: Double) -> Bool {
            Sunburst.fits(CGSize(width: width, height: 13), start: 0.15, end: 0.35, inner: 200, outer: 260)
        }
        #expect(fits(50))
        #expect(!fits(70))
    }

    /// 12時の位置の扇形は、角度の分だけ長く書ける
    @Test func topArcIsLimitedByAngle() {
        func fits(_ width: Double, turn: Double) -> Bool {
            Sunburst.fits(CGSize(width: width, height: 13), start: 0, end: turn, inner: 200, outer: 260)
        }
        // 真上に近い扇形
        #expect(fits(100, turn: 0.1))
        #expect(!fits(100, turn: 0.04))
    }

    @Test func labelIsShortenedUntilItFits() {
        #expect(Sunburst.label("Library") { $0.count <= 20 } == "Library")
        #expect(Sunburst.label("Group Containers") { $0.count <= 8 } == "Group C…")
        #expect(Sunburst.label("Group Containers") { $0.count <= 3 } == nil)
    }
}
