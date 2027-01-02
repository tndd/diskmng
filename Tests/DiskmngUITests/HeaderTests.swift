import SwiftUI
import Testing
@testable import DiskmngCore
@testable import DiskmngUI

extension ScreenTests {
    /// 一番細いウィンドウで場所の名前が出ていても、各画面の上端の行が右上の操作と重ならない
    @Test(arguments: DiskmngUI.Section.allCases) func headerFitsBesideActions(section: DiskmngUI.Section) async throws {
        let model = Sample.model()
        model.section = section
        model.largeFiles = [LargeFile(title: "disk.img", folder: Sample.root, paths: [Sample.path("disk.img")],
                                      size: 20_000_000_000, modified: 1_700_000_000, kind: .disk)]
        let screen = try await Offscreen(RootView(), model: model, width: 940, height: 600)
        defer { screen.close() }
        let row = try screen.frame("header:" + section.rawValue), actions = try screen.frame("actions")
        try screen.snapshot("header-" + section.rawValue)
        #expect(actions.maxX <= 941 && actions.minY < 1, "\(actions)")
        #expect(row.maxX <= actions.minX, "\(row) / \(actions)")
    }

    /// 右上は検索が左、場所と再スキャンが右端。場所の一覧はウィンドウの中に開き、外を押すと閉じる
    @Test func placePanelOpensAndCloses() async throws {
        let model = Sample.model()
        model.section = .disk
        let screen = try await Offscreen(RootView(), model: model, width: 940, height: 600)
        defer { screen.close() }
        #expect(try screen.frame("search").maxX < screen.frame("place").minX)
        try await screen.click("place")
        let panel = try screen.frame("places")
        try screen.snapshot("header-places")
        #expect(panel.maxX <= 941 && panel.minX > 0 && panel.maxY < 600, "\(panel)")
        try await screen.click("search", offset: CGSize(width: -400, height: 300))
        #expect(screen.probe.frames["places"] == nil)
    }
}
