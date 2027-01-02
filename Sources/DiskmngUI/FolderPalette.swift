import DiskmngCore
import Foundation

/// フォルダごとに固定した色の番号。次に起動しても変えない
@MainActor final class FolderPalette {
    /// 色の並びを変えた場合は名前も変えて、割り当て直す
    private static let key = "folderColors.2"

    private let defaults: UserDefaults
    private let home: String
    private var root = "/"
    private var colors: [String: Int]

    init(home: String, defaults: UserDefaults) {
        self.home = home
        self.defaults = defaults
        colors = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
    }

    private func anchor(_ path: String) -> String {
        FolderColors.anchor(of: Paths.display(path), root: root, home: home)
    }

    private func assign(_ anchors: [String]) {
        let before = colors.count
        FolderColors.assign(anchors, to: &colors, count: Palette.branchCount)
        if colors.count != before { defaults.set(colors, forKey: Self.key) }
    }

    /// 走査を始める時に、まだ木がなくても対象を決めておく
    func prepare(root: String) { self.root = Paths.display(root) }

    /// 大きい順に色を決めておく。どちらの図を先に開いても同じ色になる
    func prepare(_ tree: DirNode) {
        prepare(root: tree.path)
        var folders = [tree]
        if let node = tree.node(at: tree.path == Paths.dataVolume ? Paths.dataVolume + home : home), node !== tree {
            folders.append(node)
        }
        for folder in folders {
            var seen = Set<String>()
            let base = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            assign(folder.children.sorted { $0.size > $1.size }.map { anchor(base + $0.name) }
                .filter { seen.insert($0).inserted })
        }
    }

    func index(_ path: String) -> Int {
        let key = anchor(path)
        if colors[key] == nil { assign([key]) }
        return colors[key] ?? 0
    }

    /// 走査中の図で使う色の番号。結果の図と同じ色にし、まだ決まっていないフォルダには仮の色を使う。
    /// ここでは割り当てない(大きさの順が分かってから決めるため)
    func provisional(_ path: String) -> Int {
        let key = anchor(path)
        return colors[key] ?? key.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
    }
}
