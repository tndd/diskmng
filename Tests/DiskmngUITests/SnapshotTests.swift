import SwiftUI
import Testing
@testable import DiskmngCore
@testable import DiskmngUI

extension ScreenTests {
    @Test func savedSettingsAreRead() {
        let defaults = MemoryDefaults(suiteName: nil)!
        defaults.set(Theme.spaceGray.rawValue, forKey: "theme")
        defaults.set(false, forKey: "inspector")
        defaults.set(Int64(7), forKey: "trashSize")
        let model = AppModel(defaults: defaults, store: nil)
        #expect(model.theme == .spaceGray && !model.showsInspector && model.trashSize == 7)
    }

    @Test func screenDefaultsAreSavedAndApplied() {
        let defaults = MemoryDefaults(suiteName: nil)!
        let model = AppModel(defaults: defaults, store: nil)
        model.defaultMode = .list
        model.defaultFileOrder = .old
        model.defaultAppOrder = .name
        model.defaultGrowthSpan = .month
        #expect(model.mode == .list && model.appOrder == .name)
        model.mode = .sunburst

        let next = AppModel(defaults: defaults, store: nil)
        #expect(next.mode == .list && next.fileFilter.order == .old)
        #expect(next.appOrder == .name && next.growthSpan == .month)
    }

    /// 主要な画面を画像にする。見た目は .build/ui-snapshots を開いて確かめる
    @Test func mainScreens() async throws {
        let model = Sample.model()
        let projects = Sample.path("Projects")
        let modules = Candidate(id: "node_modules", title: "node_modules", detail: "作り直せます",
                                level: .regenerable, group: .easy,
                                places: [.init(path: projects, size: 8_000_000_000)])
        model.candidates = [modules]
        model.picked = [projects]
        model.largeFiles = (0..<8).map { index in
            LargeFile(title: "disk-\(index).img", folder: projects, paths: [projects + "/disk-\(index).img"],
                      size: Int64(20_000_000_000) >> index, modified: 1_700_000_000, kind: .other)
        }
        model.library.apps = (1...6).map { index in
            AppInfo(path: Sample.path("App\(index).app"), name: "見本アプリ \(index)",
                    bundleID: "example.app\(index)", size: Int64(index) * 300_000_000)
        }
        model.library.isFresh = true

        let screen = try await Offscreen(RootView(), model: model, width: 1100, height: 720)
        defer { screen.close() }
        for (name, section) in [("overview", Section.overview), ("files", .files), ("apps", .apps),
                                ("growth", .growth), ("settings", .settings)] {
            model.section = section
            try await screen.settle()
            try await Task.sleep(for: .seconds(1))
            try screen.snapshot(name)
        }
        model.section = .disk
        for mode in ViewMode.allCases {
            model.mode = mode
            try await screen.settle()
            try await Task.sleep(for: .seconds(1))
            try screen.snapshot("disk-" + mode.rawValue)
        }
    }
}
