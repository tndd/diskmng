import Foundation

/// 増えたものの種類。「何が増やしたか」を一言で言えるようにする
public enum GrowthCategory: String, Sendable, CaseIterable {
    case emulator = "エミュレータ", build = "開発の生成物", model = "AIモデル", cache = "キャッシュとログ"
    case app = "アプリのデータ", personal = "自分のファイル", other = "その他"

    public static func of(_ path: String, rules: SafetyRules) -> GrowthCategory {
        let path = Paths.display(path), parts = Set(path.split(separator: "/").map(String.init))
        func inside(_ names: String...) -> Bool {
            names.contains { path == rules.home + "/" + $0 || path.hasPrefix(rules.home + "/" + $0 + "/") }
        }
        if inside(".android/avd", "Library/Developer/CoreSimulator", "Library/Android/sdk/system-images")
            || path.hasPrefix("/Library/Developer/CoreSimulator") { return .emulator }
        if inside(".lmstudio", ".ollama", ".cache/huggingface", ".cache/lm-studio") { return .model }
        if !parts.isDisjoint(with: ["node_modules", ".build", "build", "target", "DerivedData", ".venv"]) { return .build }
        if rules.isCache(path) || rules.isLogOrTemporary(path) || inside(".gradle/caches") { return .cache }
        if path.hasPrefix("/Applications") || path.hasPrefix("/Library") || inside("Library", "Applications") { return .app }
        if let first = path.hasPrefix(rules.home + "/")
            ? path.dropFirst(rules.home.count + 1).split(separator: "/").first : nil, !first.hasPrefix(".") {
            return .personal
        }
        return .other
    }
}

/// 増えた場所。同じプロジェクトの中の複数のフォルダは1つにまとめる
public struct GrowthPlace: Sendable, Identifiable {
    public var label: String
    public var category: GrowthCategory
    /// 増えた量の多い順
    public var paths: [String]
    public var amount: Int64
    public var id: String { category.rawValue + "/" + label }

    /// 大きい順に返す
    public static func group(_ items: [(path: String, amount: Int64)], rules: SafetyRules) -> [GrowthPlace] {
        var places: [String: GrowthPlace] = [:]
        for item in items.sorted(by: { $0.amount > $1.amount }) {
            let place = GrowthPlace(label: Paths.label(item.path), category: .of(item.path, rules: rules),
                                    paths: [], amount: 0)
            places[place.id, default: place].paths.append(item.path)
            places[place.id]!.amount += item.amount
        }
        return places.values.sorted { ($0.amount, $1.id) > ($1.amount, $0.id) }
    }
}
