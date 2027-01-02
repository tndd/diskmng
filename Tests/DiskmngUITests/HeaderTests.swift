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
}
