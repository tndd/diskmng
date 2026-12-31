/// 図の色の決め方。最上位のフォルダごとに色を固定し、中身は同じ色を引き継ぐ
public enum FolderColors {
    /// path の色を決めるフォルダ。パスはどれも表示用(Paths.display)で渡す。
    /// 対象がホームを含む場合、ホームの中はホーム直下のフォルダで決める。
    /// これで「ホーム」と「ディスク全体」で同じ色になる
    public static func anchor(of path: String, root: String, home: String) -> String {
        func first(below base: String) -> String? {
            let prefix = base.hasSuffix("/") ? base : base + "/"
            guard path.hasPrefix(prefix), let name = path.dropFirst(prefix.count).split(separator: "/").first
            else { return nil }
            return prefix + name
        }
        let rootInsideHome = root.hasPrefix(home + "/")
        if !rootInsideHome, let anchor = first(below: home) { return anchor }
        return first(below: root) ?? path
    }

    /// まだ色のないフォルダに、並びの中で一番使われていない色を順に割り当てる。決まった色は変えない
    public static func assign(_ anchors: [String], to colors: inout [String: Int], count: Int) {
        var used = [Int](repeating: 0, count: count)
        for anchor in anchors { if let color = colors[anchor], color < count { used[color] += 1 } }
        for anchor in anchors where colors[anchor] == nil {
            let color = used.indices.min { used[$0] < used[$1] } ?? 0
            colors[anchor] = color
            used[color] += 1
        }
    }
}
