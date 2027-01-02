import SwiftUI
import Testing
@testable import DiskmngCore
@testable import DiskmngUI

/// 列の幅、スクロールバー、マップの枠の使い回し
extension ScreenTests {
    private func disk(_ mode: ViewMode, width: CGFloat = 940) async throws -> (AppModel, Offscreen) {
        let model = Sample.model()
        model.section = .disk
        model.mode = mode
        return (model, try await Offscreen(DiskView(), model: model, width: width, height: 600))
    }

    @Test(arguments: [860, 940, 1180]) func columnsAreNeverCut(width: Int) async throws {
        let (model, screen) = try await disk(.list, width: CGFloat(width))
        defer { screen.close() }
        let names = ["Developer", "Movies", "Developer", "Movies", "Developer"]
        model.showColumns((1...names.count).map { Sample.root + "/" + names.prefix($0).joined(separator: "/") })
        try await screen.settle()
        let area = try screen.frame("columns")
        #expect(try screen.scroll("columns").maxX > 0)
        let columns = screen.probe.frames.filter { $0.key.hasPrefix("column:") }.map(\.value)
        // 一部だけ見えている列がない
        #expect(!columns.contains { $0.minX < area.minX - 1 && $0.maxX > area.minX + 1 }, "\(columns) / \(area)")
        #expect(!columns.contains { $0.minX < area.maxX - 1 && $0.maxX > area.maxX + 1 }, "\(columns) / \(area)")
        try screen.snapshot("list-width-\(width)")
    }

    @Test func scrollerCanBeDragged() async throws {
        let (_, screen) = try await disk(.list)
        defer { screen.close() }
        let name = "column:" + Sample.root, area = try screen.frame(name)
        #expect(try screen.scroll(name).y == 0)
        try await screen.drag(name, from: CGPoint(x: area.width - 3, y: 30), by: CGSize(width: 0, height: area.height))
        let end = try screen.scroll(name)
        #expect(end.maxY > 50 && abs(end.y - end.maxY) < 2, "\(end)")
        try await screen.drag(name, from: CGPoint(x: area.width - 3, y: area.height - 30),
                              by: CGSize(width: 0, height: -area.height))
        #expect(try screen.scroll(name).y < 2)
    }

    @Test func mapSelectsAndEnters() async throws {
        let (model, screen) = try await disk(.treemap)
        defer { screen.close() }
        let area = try screen.frame("treemap")
        // 右下の隅には、展開できない小さい枠がある。左上の帯は一番大きいフォルダ
        let corner = CGSize(width: -area.width / 2 + 30, height: -area.height / 2 + 10)
        try await screen.click("treemap", offset: corner)
        let chosen = try #require(model.selected)
        #expect(model.selection == [chosen])
        try screen.snapshot("map-selected")
        try await screen.click("treemap", count: 2, offset: corner)
        #expect(model.current?.path == chosen)
        #expect(model.selection.isEmpty)
        try screen.snapshot("map-entered")
    }

    @Test func clickOnHiddenFolderDoesNothing() {
        let model = Sample.model()
        let inside = Sample.path("Developer", "Movies")
        #expect(!model.click(inside, in: Sample.path("Developer")))
        #expect(model.selection.isEmpty)
        #expect(model.click(Sample.path("Developer"), in: Sample.root))
        #expect(model.selected == Sample.path("Developer"))
        // 選択を外から変えたら、古い起点は使わない
        model.selection = [Sample.path("Movies")]
        #expect(model.selected == Sample.path("Movies"))
    }
}
