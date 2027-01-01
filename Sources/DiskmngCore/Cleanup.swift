import Foundation

/// 概要に出す「消せる候補」の1行。複数の場所をまとめて持ち、場所ごとに選べる
public struct Candidate: Identifiable, Sendable, Codable {
    public enum Group: String, Sendable, Codable {
        /// すぐ消せる
        case easy
        /// 確かめてから消す
        case caution
        /// 作り直せるが、最近触っているプロジェクトのもの。消すと次のビルドが遅くなる
        case active
    }
    public struct Place: Identifiable, Sendable, Codable, Hashable {
        public var path: String
        public var size: Int64
        public var id: String { path }
    }
    public var id: String
    public var title: String
    public var detail: String
    public var level: Safety
    public var group: Group
    /// 大きい順
    public var places: [Place] = []

    public var size: Int64 { places.reduce(0) { $0 + $1.size } }
    public var paths: [String] { places.map(\.path) }
}

public enum Cleanup {
    /// これだけ触っていないプロジェクトの生成物を候補にする
    public static let staleAge: Int64 = 180 * 86_400
    static let oldDownloadAge: Int64 = 365 * 86_400
    /// 使っているプロジェクトの生成物は、これより小さければ挙げない
    static let activeMinimum: Int64 = 10_000_000

    /// 中のファイルを1つだけ消すと壊れるフォルダ
    private static let bundles = [".app", ".framework", ".photoslibrary", ".xcodeproj", ".git"]

    private static func touched(_ node: DirNode) -> Int64 {
        let parent = node.parent
        return max(parent?.ownModified ?? node.modified,
                   parent?.children.filter { $0 !== node }.map(\.modified).max() ?? 0)
    }

    /// 消せる候補。大きい順で、minimum に満たないものは出さない
    public static func candidates(_ tree: DirNode, rules: SafetyRules, now: Date = Date(),
                                  minimum: Int64 = 100_000_000,
                                  exists: (String) -> Bool = { _ in true }) -> [Candidate] {
        let time = Int64(now.timeIntervalSince1970)
        var found: [String: Candidate] = [:]
        func add(_ id: String, _ title: String, _ detail: String, _ level: Safety, _ path: String, _ size: Int64,
                 group: Candidate.Group? = nil) {
            guard level != .protected, exists(path) else { return }
            found[id, default: Candidate(id: id, title: title, detail: detail, level: level,
                                         group: group ?? (level == .regenerable ? .easy : .caution))]
                .places.append(.init(path: path, size: size))
        }

        // 丸ごとではなく中身を消す場所
        let contents = [rules.home + "/Library/Caches": ("ユーザーのキャッシュ", "caches"),
                        rules.home + "/Library/Logs": ("ログ", "logs")]
        let names = SafetyRules.developerNames.union(["Caches", "Logs", "Downloads", ".cache"])
        tree.walk { node in
            // パスの組み立てと照合は遅いので、関係する名前のフォルダだけで行う。
            // 走査の対象そのものの名前は絶対パスなので、必ず調べる
            guard node.parent == nil || names.contains(node.name) else { return true }
            let path = Paths.display(node.path)
            if let (title, id) = contents[path] {
                for item in Items.children(of: node, listFiles: true)
                where item.kind != .rest && !item.name.hasPrefix("com.apple.") {
                    add(id, title, path, .regenerable, item.path, item.size)
                }
                return false
            }
            if path == rules.home + "/.cache" {
                // AI のモデルのように取り直すのが大変なものも入るので、中を1つずつ判定する
                for item in Items.children(of: node, listFiles: true) where item.kind != .rest {
                    let inside = Paths.display(item.path), verdict = rules.verdict(for: inside)
                    if verdict.level == .regenerable {
                        add("tools", "ツールのキャッシュ", path, .regenerable, item.path, item.size)
                    } else {
                        add(item.path, rules.developerArtifact(inside)?.title ?? item.name, inside, verdict.level,
                            item.path, item.size)
                    }
                }
                return false
            }
            if path == rules.home + "/Downloads" {
                for item in Items.children(of: node, listFiles: true)
                where item.kind != .rest && item.modified > 0 && time - item.modified > oldDownloadAge {
                    add("downloads", "古いダウンロード", "1年以上前のもの", .caution, item.path, item.size)
                }
                return false
            }
            guard let verdict = rules.developerArtifact(path) else { return true }
            let name = (path as NSString).lastPathComponent
            if ["node_modules", "target", ".build", "build", ".cxx", ".venv"].contains(name) {
                if time - touched(node) > staleAge {
                    add("stale:" + name, name, "半年以上触っていないプロジェクト", verdict.level, node.path, node.size)
                } else if node.size >= activeMinimum {
                    add("active:" + name, name, "最近触っているプロジェクト", verdict.level, node.path, node.size,
                        group: .active)
                }
            } else {
                add(node.path, verdict.title ?? name, path, verdict.level, node.path, node.size)
            }
            return false
        }
        return found.values.map { candidate in
            var candidate = candidate
            candidate.places.sort { ($0.size, $1.path) > ($1.size, $0.path) }
            return candidate
        }.filter { $0.size >= minimum }.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
    }

    /// 走査で見つけた大きいファイル。大きい順。
    /// ホームの中だけを対象にし、触らない場所と、アプリなどの部品になっているものは除く
    public static func largeFiles(_ tree: DirNode, rules: SafetyRules, trash: TrashBin = TrashBin(),
                                  exists: (String) -> Bool = { _ in true }) -> [Item] {
        let start = tree.node(at: rules.home) ?? tree.node(at: Paths.dataVolume + rules.home) ?? tree
        var result: [Item] = []
        let trashName = (trash.path as NSString).lastPathComponent
        start.walk { node in
            if bundles.contains(where: { node.name.hasSuffix($0) })
                || node.name == trashName && trash.contains(node.path) { return false }
            // パスの組み立てと並べ替えは、大きいファイルがあるフォルダだけで行う
            guard !node.bigFiles.isEmpty || node.countedLinks.contains(where: { $0.size >= 50_000_000 })
            else { return true }
            let found = Items.children(of: node, listFiles: false)
            result += found.filter { item in
                item.kind == .file && rules.verdict(for: Paths.display(item.path)).level != .protected
                    && exists(item.path)
            }
            return true
        }
        return result.sorted { $0.size > $1.size }
    }
}
