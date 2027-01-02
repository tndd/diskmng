import AppKit
import SwiftUI
import Testing
@testable import DiskmngCore
@testable import DiskmngUI

/// 移動した後の選択と「戻る」。見えていないものを消す対象にしない
extension ScreenTests {
    private var first: String { Sample.path("Developer") }
    private var inner: String { Sample.path("Developer", "Movies") }

    private func list() async throws -> (AppModel, Offscreen) {
        let model = Sample.model()
        model.section = .disk
        model.mode = .list
        return (model, try await Offscreen(DiskView(), model: model, width: 940, height: 600))
    }

    @Test func doubleClickLeavesNothingChosen() async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        try await screen.click("row:" + first, count: 2)
        #expect(model.current?.path == first)
        #expect(model.selection.isEmpty && model.chosen.isEmpty)
        #expect(screen.probe.frames["remove"] == nil, "消すボタンを残さない")
        // 2列目でも同じ
        try await screen.click("row:" + inner)
        #expect(screen.probe.frames["remove"] != nil)
        try await screen.click("row:" + Sample.path("Developer", "Movies", "Developer"), count: 2)
        #expect(model.current?.path == Sample.path("Developer", "Movies", "Developer"))
        #expect(model.selection.isEmpty)
    }

    /// 円もマップと同じく1回で入る。ダブルクリックの2回目で、さらに奥へは進まない
    @Test(arguments: [1, 2]) func sunburstClickOpens(count: Int) async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        model.mode = .sunburst
        try await screen.settle()
        // 一番内側の輪の、12時のすぐ右。一番大きいフォルダがある
        let frame = try screen.frame("sunburst")
        let radius = (min(frame.width, frame.height) / 2 - 8) * 0.37
        let offset = CGSize(width: radius * 0.5, height: -radius * 0.86)
        try await screen.click("sunburst", offset: offset, modifiers: .command)
        #expect(model.current?.path == Sample.root && model.selection == [first])
        try await screen.click("sunburst", count: count, offset: offset)
        #expect(model.current?.path == first)
        #expect(model.selection.isEmpty)
        // 中央で上の階層へ
        try await screen.click("sunburst")
        #expect(model.current?.path == Sample.root)
    }

    @Test func returnOpensWhatIsSelected() async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        try await screen.click("row:" + first)
        try await screen.click("row:" + inner)
        try await screen.click("back")
        #expect(model.selection == [first])
        try await screen.press(.return)
        #expect(model.current?.path == first)
    }

    @Test func backInDiagramSkipsColumnChanges() async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        try await screen.click("row:" + first, count: 2)
        try await screen.click("row:" + inner)
        model.mode = .treemap
        model.goBack()
        #expect(model.current?.path == Sample.root)
        #expect(model.selection == [first])
        #expect(!model.canGoBack)
    }

    @Test func revealScrollsToRow() async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        for folder in [[], ["Developer"]] {
            // 開いていないフォルダの中と、今の一覧の中
            for name in ["Backups", "Library"] {
                let path = ([Sample.root] + folder + [name]).joined(separator: "/")
                model.reveal(path: path)
                try await screen.settle()
                let list = try screen.frame("column:" + (path as NSString).deletingLastPathComponent)
                let row = try screen.frame("row:" + path)
                #expect(row.minY >= list.minY - 1 && row.maxY <= list.maxY + 1, "\(row) / \(list)")
            }
        }
    }

    /// まとめた行は、どの列で選んでも消す対象にしない
    @Test func summaryRowsAreNeverChosen() throws {
        let model = Sample.model()
        model.section = .disk
        for folder in [first, inner] {
            let id = folder + "/\u{0}rest"
            model.selection = [id]
            #expect(model.item(at: id)?.kind == .rest)
            #expect(model.chosen.isEmpty)
        }
        #expect(CartItem(path: NSTemporaryDirectory() + "\u{0}more", size: 0) == nil)
    }

    /// 選ぶだけでは行を作り直さない。中身や並べ方が変わった時だけ作る
    @Test func selectingKeepsColumnContents() async throws {
        let (model, screen) = try await list()
        defer { screen.close() }
        try await screen.click("row:" + first)
        let before = screen.probe.built
        try await screen.click("row:" + Sample.path("Library"))
        try await screen.press(.down)
        #expect(screen.probe.built.filter { $0 == Sample.root }.count == before.filter { $0 == Sample.root }.count)
        model.colorMode = .safety
        try await screen.settle()
        #expect(screen.probe.built.filter { $0 == Sample.root }.count == before.filter { $0 == Sample.root }.count + 1)
    }

    /// 1000行の列を3つ開いて ↓ を押す。CPU 時間は機械で変わるので、大きく外れた時だけ失敗にする
    @Test func arrowKeyStaysLightInLongColumns() async throws {
        let root = DirNode(name: Sample.root)
        func fill(_ folder: DirNode, depth: Int) {
            for index in 0..<1000 {
                let child = DirNode(name: "folder-\(index)", parent: folder)
                child.ownSize = Int64(2_000_000 - index * 1000)
                folder.children.append(child)
                if depth < 2, index == 0 { fill(child, depth: depth + 1) }
            }
        }
        fill(root, depth: 0)
        root.aggregate()
        let (model, screen) = try await list()
        defer { screen.close() }
        model.show(root)
        try await screen.settle()
        try await screen.click("row:" + Sample.path("folder-0"))
        try await screen.click("row:" + Sample.path("folder-0", "folder-0"))
        try await screen.press(.right)
        var times: [Double] = []
        for _ in 0..<6 {
            times.append(try screen.time(.down))
            try await Task.sleep(for: .milliseconds(600))
        }
        print("↓ 1回: " + times.map { String(format: "%.0fms", $0) }.joined(separator: " "))
        #expect(times.sorted()[times.count / 2] < 150)
    }
}
