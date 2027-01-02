import AppKit
import DiskmngCore
import Observation
import SwiftUI

/// 入っているアプリと関連ファイル、アプリのない残骸
@MainActor @Observable
final class AppLibrary {
    /// 測るのに時間がかかるので記録し、次に起動した時はその値から出す
    var apps: [AppInfo] = []
    /// 関連するデータの大きさ
    private(set) var data: [String: Int64] = [:]
    private(set) var isLoading = false
    private(set) var related: [RelatedFile] = []
    private(set) var leftovers: [RelatedFile]?
    private(set) var selected: String?
    /// 選んだアプリの関連ファイルを探している間
    private(set) var isFinding = false
    var checked = Set<String>()
    var showsLeftovers = false {
        didSet {
            guard showsLeftovers != oldValue else { return }
            select(nil)
            if showsLeftovers { Task { await loadLeftovers() } }
        }
    }
    /// 起動してから一覧を作り直したか。テストでは、見本を置いてから true にして実機を調べさせない
    @ObservationIgnored var isFresh = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    private struct Record: Codable {
        var apps: [AppInfo]
        var data: [String: Int64]
    }

    var current: AppInfo? { apps.first { $0.id == selected } }

    func total(_ app: AppInfo) -> Int64 { app.size + (data[app.id] ?? 0) }

    /// 選んでいるもの。大きさも添える
    var chosen: [(path: String, size: Int64)] {
        var sizes = Dictionary((related + (leftovers ?? [])).map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        if let current { sizes[current.path] = current.size }
        return checked.sorted().map { ($0, sizes[$0] ?? 0) }
    }

    /// 消そうとしているアプリが起動中なら、そのアプリ
    var runningApp: AppInfo? {
        guard let current, checked.contains(current.path) else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: current.bundleID).isEmpty ? nil : current
    }

    func load() async {
        guard !isLoading, !isFresh else { return }
        isLoading = true
        defer { isLoading = false }
        if apps.isEmpty, let saved = defaults.data(forKey: "apps"),
           let record = try? JSONDecoder().decode(Record.self, from: saved) {
            apps = record.apps.filter { FileManager.default.fileExists(atPath: $0.path) }
            data = record.data
        }
        let found = await Task.detached { AppCatalog().apps() }.value
        let known = Dictionary(apps.map { ($0.id, $0.size) }, uniquingKeysWith: { a, _ in a })
        // 見て分かるほど変わっていなければ、前の値のままにして並びを動かさない
        apps = found.map { app in
            var app = app
            if let old = known[app.id], !Motion.sizeMoved(old, app.size) { app.size = old }
            return app
        }
        // 1つ測るたびに並べ替えると画面が落ち着かないので、全部測ってからまとめて反映する
        let sizes = await Task.detached(priority: .utility) {
            found.map { app in
                (app.id, AppCatalog().relatedFiles(for: app).filter(\.preselected).reduce(Int64(0)) { $0 + $1.size })
            }
        }.value
        for (id, size) in sizes where data[id].map({ Motion.sizeMoved($0, size) }) ?? true { data[id] = size }
        isFresh = true
        if let record = try? JSONEncoder().encode(Record(apps: apps, data: data)) { defaults.set(record, forKey: "apps") }
    }

    /// 取り消しでアプリが戻った時などに、一覧を作り直す
    func reload() {
        guard isFresh else { return }
        isFresh = false
        Task {
            await load()
            if showsLeftovers { await loadLeftovers() }
        }
    }

    func select(_ id: String?) {
        selected = id
        related = []
        checked = []
        isFinding = current != nil
        guard let app = current else { return }
        Task {
            let found = await Task.detached { AppCatalog().relatedFiles(for: app) }.value
            guard selected == app.id else { return }
            withAnimation(soft(0.3)) {
                isFinding = false
                related = found
                if !app.isSystem { checked = Set(found.filter(\.preselected).map(\.path) + [app.path]) }
            }
        }
    }

    /// 落とされたアプリや検索で選んだアプリを開く。アプリケーションフォルダの外にあってもよい
    func open(path: String) async -> Bool {
        showsLeftovers = false
        if !apps.contains(where: { $0.path == path }) {
            guard let app = await Task.detached(operation: { AppCatalog().app(at: path) }).value else { return false }
            if !apps.contains(where: { $0.path == path }) { apps.append(app) }
        }
        select(path)
        return true
    }

    /// 消したものを一覧から外す。他のアプリは測り直さない
    func forgetMissing() {
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
        apps.removeAll { !exists($0.path) }
        related.removeAll { !exists($0.path) }
        leftovers?.removeAll { !exists($0.path) }
        checked = checked.filter(exists)
        if current == nil, selected != nil { select(nil) }
    }

    private func loadLeftovers() async {
        let found = await Task.detached {
            let catalog = AppCatalog()
            return catalog.leftovers(installed: catalog.installedIDs()) {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
        }.value
        withAnimation(soft()) { leftovers = found }
    }
}

/// アプリのアイコン。マウスを重ねるたびに取り直さない
@MainActor enum AppIcon {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ path: String) -> NSImage {
        if let image = cache.object(forKey: path as NSString) { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}

extension AppModel {
    /// アプリの画面を開いて、関連ファイルを調べる
    func showApp(_ path: String) {
        section = .apps
        Task { if await !library.open(path: path) { message = "アプリとして読めませんでした: \(Paths.short(path))" } }
    }
}
