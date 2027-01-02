import AppKit
import SwiftUI
import Testing
@testable import DiskmngCore
@testable import DiskmngUI

/// 画面を描くテスト。CI には入れず、手元で回す。1つのアプリを共有するので順に実行する
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
@MainActor struct ScreenTests {
    private let second = Sample.path("Developer")
    private let third = Sample.path("Developer", "Movies")
    private let fourth = Sample.path("Developer", "Movies", "Developer")

    private func disk(height: CGFloat = 600) async throws -> (AppModel, Offscreen) {
        let model = Sample.model()
        model.section = .disk
        model.mode = .list
        let screen = try await Offscreen(DiskView(), model: model, width: 940, height: height)
        return (model, screen)
    }

    /// 一番右の列まで送ってあること
    private func expectTrailing(_ screen: Offscreen, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let columns = try screen.scroll("columns")
        #expect(abs(columns.x - columns.maxX) < 1, "横の位置 \(columns.x) / \(columns.maxX)", sourceLocation: sourceLocation)
    }

    /// 帯の左端が開いている行に、右端が次の列の先頭に合っていること。画面の外の行は列の端に留める
    private func expectBand(_ screen: Offscreen, from folder: String, to opened: String,
                            sourceLocation: SourceLocation = #_sourceLocation) throws {
        let area = try screen.frame("band:" + folder)
        let band = try #require(screen.probe.bands[folder], sourceLocation: sourceLocation)
        let list = try screen.frame("column:" + folder)
        let row = try screen.frame("row:" + opened)
        let top = min(area.maxY - 3, max(area.minY, row.minY))
        let bottom = max(top + 3, min(area.maxY, row.maxY))
        #expect(abs(area.minY - list.minY) < 1, sourceLocation: sourceLocation)
        #expect(abs(area.minY + band.top - top) < 1, "帯の上端 \(area.minY + band.top) / 行 \(row)",
                sourceLocation: sourceLocation)
        #expect(abs(area.minY + band.bottom - bottom) < 1, "帯の下端 \(area.minY + band.bottom) / 行 \(row)",
                sourceLocation: sourceLocation)
        #expect(band.end > band.start, sourceLocation: sourceLocation)
    }

    @Test func clickingOpensColumnsAndFollows() async throws {
        let (model, screen) = try await disk()
        defer { screen.close() }
        try screen.snapshot("list-1")
        #expect(try screen.scroll("columns").maxX == 0)

        try await screen.click("row:" + second)
        #expect(model.columns == [second])
        try expectBand(screen, from: Sample.root, to: second)

        try await screen.click("row:" + third)
        try await screen.click("row:" + fourth)
        #expect(model.columns == [second, third, fourth])
        #expect(model.selection == [fourth])
        #expect(try screen.scroll("columns").maxX > 0, "4列は横にはみ出す")
        try expectTrailing(screen)
        try expectBand(screen, from: third, to: fourth)
        try screen.snapshot("list-4")
    }

    @Test func backButtonRestoresColumns() async throws {
        let (model, screen) = try await disk()
        defer { screen.close() }
        try await screen.click("row:" + second)
        try await screen.click("row:" + third)
        try await screen.click("row:" + fourth)

        try await screen.click("back")
        #expect(model.columns == [second, third])
        try expectTrailing(screen)
        try expectBand(screen, from: second, to: third)
        #expect(screen.probe.frames["column:" + fourth] == nil)

        try await screen.click("back")
        try await screen.click("back")
        #expect(model.columns.isEmpty)
        #expect(try screen.scroll("columns").x == 0)
        #expect(!model.canGoBack)
    }

    @Test func bandFollowsVerticalScroll() async throws {
        let (_, screen) = try await disk(height: 500)
        defer { screen.close() }
        try await screen.click("row:" + second)
        let column = "column:" + Sample.root
        #expect(try screen.scroll(column).maxY > 100, "一番左の列は縦にはみ出す")
        let before = try screen.frame("row:" + second).minY

        try await screen.scroll(column, toY: 40)
        #expect(abs(before - (try screen.frame("row:" + second).minY) - 40) < 1)
        try expectBand(screen, from: Sample.root, to: second)

        // 開いた行が上へ出たら、帯は列の上端に留まる
        try await screen.scroll(column, toY: try screen.scroll(column).maxY)
        let area = try screen.frame("band:" + Sample.root)
        let band = try #require(screen.probe.bands[Sample.root])
        #expect(band.top == 0 && abs(band.bottom - 3) < 1, "\(band) \(area)")
        try screen.snapshot("list-scrolled")
    }

    @Test func arrowKeys() async throws {
        let (model, screen) = try await disk()
        defer { screen.close() }
        try await screen.press(.down)
        #expect(model.selection.count == 1)
        try await screen.click("row:" + second)
        try await screen.press(.right)
        #expect(model.columns.first == second)
        #expect(model.selection.first?.hasPrefix(second + "/") == true)
        try await screen.press(.left)
        #expect(model.selection == [second])
        try await screen.press(.return)
        #expect(model.current?.path == second)
    }

    @Test func doubleClickEntersFolder() async throws {
        let (model, screen) = try await disk()
        defer { screen.close() }
        try await screen.click("row:" + second, count: 2)
        #expect(model.current?.path == second)
        try screen.snapshot("list-double-click")
        // 2回目のクリックでも1回押しが動くが、入ったフォルダ自身は右の列に足さない
        #expect(model.columns.isEmpty)
        #expect(screen.probe.bands[second] == nil && screen.probe.frames["band:" + second] == nil)
    }
}
