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
        try await screen.drag(name, from: CGPoint(x: area.width + 3, y: 30), by: CGSize(width: 0, height: area.height))
        let end = try screen.scroll(name)
        #expect(end.maxY > 50 && abs(end.y - end.maxY) < 2, "\(end)")
        try await screen.drag(name, from: CGPoint(x: area.width + 3, y: area.height - 30),
                              by: CGSize(width: 0, height: -area.height))
        #expect(try screen.scroll(name).y < 2)
    }

    /// 1回のクリックで、押した枠のフォルダへ入る。ダブルクリックでも、その先のフォルダまでは入らない
    @Test(arguments: [1, 2]) func mapClickEntersFolder(count: Int) async throws {
        let (model, screen) = try await disk(.treemap)
        defer { screen.close() }
        let area = try screen.frame("treemap")
        try screen.snapshot("map-root")
        // 左上の帯は、一番大きいフォルダの名前
        try await screen.click("treemap", count: count,
                               offset: CGSize(width: -area.width / 2 + 30, height: -area.height / 2 + 10))
        #expect(model.current?.path == Sample.path("Developer"))
        #expect(model.selection.isEmpty)
        try screen.snapshot("map-entered")
    }

    /// 深い枠へ一度に入っても、「戻る」は1階層ずつ上がる。枠のどこを押しても効く
    @Test func backClimbsOneLevelAtATime() async throws {
        let (model, screen) = try await disk(.treemap)
        defer { screen.close() }
        let deep = Sample.path("Developer", "Movies", "Developer")
        model.activate(deep)
        try await screen.settle()
        #expect(model.current?.path == deep)
        let corners = [CGSize(width: -11, height: 10), CGSize(width: 11, height: -10), CGSize(width: -11, height: -10)]
        var left = deep
        for corner in corners {
            try await screen.click("back", offset: corner)
            #expect(model.current?.path == (left as NSString).deletingLastPathComponent)
            #expect(model.selection == [left])
            left = (left as NSString).deletingLastPathComponent
        }
        #expect(model.current?.path == Sample.root && !model.canGoBack)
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

    @Test func mapUsesCurrentFrame() {
        let parent = CGRect(x: 0, y: 0, width: 400, height: 200)
        let point = CGPoint(x: 50, y: 60)
        let child = CGRect(x: 10, y: 40, width: 100, height: 100)
        let moving = MapFrame(rects: [parent, child])
        let shifted = MapFrame(rects: [parent, child.offsetBy(dx: 150, dy: 0)])
        #expect(moving.index(at: point) == 1)
        #expect(shifted.index(at: point) == 0)
        #expect(moving.index(at: nil) == nil)
        #expect(moving.index(at: CGPoint(x: -1, y: 5)) == nil)
    }

    /// 右クリックではカードが出るだけで選ばない。選ぶのはカードの中
    @Test(arguments: [ViewMode.treemap, .sunburst]) func rightClickOpensCard(mode: ViewMode) async throws {
        let (model, screen) = try await disk(mode)
        defer { screen.close() }
        let name = mode == .treemap ? "treemap" : "sunburst", area = try screen.frame(name)
        let radius = (min(area.width, area.height) / 2 - 8) * 0.37
        let point = mode == .treemap ? CGPoint(x: 30, y: 10)
            : CGPoint(x: area.width / 2 + radius * 0.5, y: area.height / 2 - radius * 0.86)
        try await screen.rightClick(name, at: point)
        #expect(model.selection.isEmpty && model.current?.path == Sample.root)
        try screen.snapshot("card-" + mode.rawValue)
        try await screen.click("card-select")
        #expect(model.selection == [Sample.path("Developer")])
        #expect(model.current?.path == Sample.root, "カードの下の図は動かない")
        // 閉じるためのクリックでは、中へ入らない
        try await screen.rightClick(name, at: point)
        try await screen.click(name, offset: CGSize(width: point.x - area.width / 2, height: point.y - area.height / 2))
        #expect(model.current?.path == Sample.root)
    }

    /// esc はカードを閉じ、次の esc で戻る
    @Test(arguments: [ViewMode.treemap, .sunburst, .list]) func escapeGoesBack(mode: ViewMode) async throws {
        let (model, screen) = try await disk(mode)
        defer { screen.close() }
        model.open(try #require(model.tree?.node(at: Sample.path("Developer"))))
        try await screen.settle()
        if mode != .list {
            let name = mode == .treemap ? "treemap" : "sunburst", area = try screen.frame(name)
            let radius = (min(area.width, area.height) / 2 - 8) * 0.37
            try await screen.rightClick(name, at: mode == .treemap ? CGPoint(x: 30, y: 10)
                : CGPoint(x: area.width / 2 + radius * 0.5, y: area.height / 2 - radius * 0.86))
            try await screen.press(.escape)
            #expect(model.current?.path == Sample.path("Developer"), "1回目はカードを閉じるだけ")
        }
        try await screen.press(.escape)
        #expect(model.current?.path == Sample.root)
    }

    @Test func mapCommandClickThenReturn() async throws {
        let (model, screen) = try await disk(.treemap)
        defer { screen.close() }
        let area = try screen.frame("treemap")
        try await screen.click("treemap", offset: CGSize(width: -area.width / 2 + 30, height: -area.height / 2 + 10),
                               modifiers: .command)
        #expect(model.current?.path == Sample.root)
        #expect(model.selection == [Sample.path("Developer")])
        try await screen.press(.return)
        #expect(model.current?.path == Sample.path("Developer"))
    }

    @Test func horizontalDragStopsAtColumnBoundary() async throws {
        let (model, screen) = try await disk(.list)
        defer { screen.close() }
        let names = ["Developer", "Movies", "Developer", "Movies", "Developer"]
        model.showColumns((1...names.count).map { Sample.root + "/" + names.prefix($0).joined(separator: "/") })
        try await screen.settle()
        let area = try screen.frame("columns")
        let step = try screen.frame("column:" + Sample.root).width + 24
        try await screen.drag("columns", from: CGPoint(x: area.width - 30, y: area.height + 3),
                              by: CGSize(width: -area.width * 0.23, height: 0))
        let pos = try screen.scroll("columns")
        #expect(pos.x > 0 && pos.x < pos.maxX)
        #expect(abs(pos.x - (pos.x / step).rounded() * step) < 2, "\(pos.x) / \(step)")
    }

    /// スクロールバーが行に重ならず、右端の「>」を押しても行が開く
    @Test(arguments: [10, 7, 4]) func rowOpensAtRightEdge(inset: Int) async throws {
        let (model, screen) = try await disk(.list)
        defer { screen.close() }
        #expect(try screen.scroll("column:" + Sample.root).maxY > 0, "縦のつまみが出ている")
        let path = Sample.path("Library"), row = try screen.frame("row:" + path)
        try await screen.click("row:" + path, offset: CGSize(width: row.width / 2 - CGFloat(inset), height: 0))
        #expect(model.selection == [path])
        #expect(model.columns == [path])
    }

    /// 横のスクロールバーが、列の一番下に見えている行に重ならない
    @Test func rowOpensAtBottomEdge() async throws {
        let (model, screen) = try await disk(.list)
        defer { screen.close() }
        let names = ["Developer", "Movies", "Developer", "Movies", "Developer"]
        model.showColumns((1...names.count).map { Sample.root + "/" + names.prefix($0).joined(separator: "/") })
        try await screen.settle()
        let area = try screen.frame("columns")
        #expect(try screen.scroll("columns").maxX > 0, "横のつまみが出ている")
        let y = area.maxY - 5
        // つまみのある右寄りの列で、下端にかかっている行
        let row = try #require(screen.probe.frames.filter {
            $0.key.hasPrefix("row:") && $0.value.minY < y && $0.value.maxY > y && $0.value.maxX < area.maxX
        }.max { $0.value.minX < $1.value.minX })
        try await screen.click(row.key, offset: CGSize(width: 0, height: y - row.value.midY))
        #expect(model.selection == [String(row.key.dropFirst(4))])
    }

    /// 横のつまみを動かす間は、列の境目へ飛ばずにポインタに付いてくる
    @Test func horizontalDragFollowsPointer() async throws {
        let (model, screen) = try await disk(.list)
        defer { screen.close() }
        let names = ["Developer", "Movies", "Developer", "Movies", "Developer"]
        model.showColumns((1...names.count).map { Sample.root + "/" + names.prefix($0).joined(separator: "/") })
        try await screen.settle()
        let area = try screen.frame("columns")
        var places: [CGFloat] = []
        try await screen.drag("columns", from: CGPoint(x: area.width - 30, y: area.height + 3),
                              by: CGSize(width: -area.width * 0.3, height: 0), steps: 20) {
            places.append(try screen.scroll("columns").x)
            if places.count == 10 { try screen.snapshot("list-dragging") }
        }
        let jumps = zip(places, places.dropFirst()).map { abs($0 - $1) }
        #expect(Set(places.map { Int($0) }).count > 12, "\(places)")
        #expect(jumps.max() ?? 0 < 80, "\(places)")
    }

    /// 他へ移ったキー入力は、図をクリックすると戻る
    @Test(arguments: [ViewMode.treemap, .sunburst]) func clickBringsKeysBack(mode: ViewMode) async throws {
        let (model, screen) = try await disk(mode)
        defer { screen.close() }
        let name = mode == .treemap ? "treemap" : "sunburst", area = try screen.frame(name)
        let radius = (min(area.width, area.height) / 2 - 8) * 0.37
        let offset = mode == .treemap ? CGSize(width: -area.width / 2 + 30, height: -area.height / 2 + 10)
            : CGSize(width: radius * 0.5, height: -radius * 0.86)
        try await screen.dropFocus()
        try await screen.press(.down)
        #expect(model.selection.isEmpty)
        try await screen.click(name, offset: offset, modifiers: .command)
        #expect(model.selection == [Sample.path("Developer")])
        try await screen.press(.down)
        #expect(model.selection == [Sample.path("Movies")])
    }
}
