import Foundation

/// 作り直せる生成物など、開発で溜まるフォルダ
public struct DeveloperArtifact: Identifiable, Sendable {
    public var path: String
    public var size: Int64
    /// 生成物自身を除いた、プロジェクトの最終更新
    public var touched: Int64
    public var verdict: Verdict
    public var id: String { path }
}

/// 概要に出す「消せる候補」の1行。複数の場所をまとめて持てる
public struct Candidate: Identifiable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var level: Safety
    public var paths: [String] = []
    public var size: Int64 = 0

    mutating func add(_ path: String, _ bytes: Int64) {
        paths.append(path)
        size += bytes
    }
}

public enum Cleanup {
    /// これだけ触っていないプロジェクトの生成物を候補にする
    public static let staleAge: Int64 = 180 * 86_400
    static let oldDownloadAge: Int64 = 365 * 86_400

    /// 中のファイルを1つだけ消すと壊れるフォルダ
    private static let bundles = [".app", ".framework", ".photoslibrary", ".xcodeproj", ".git"]

    private static let titles = [
        "DerivedData": "Xcode の DerivedData", "iOS DeviceSupport": "実機のサポートファイル",
        "Caches": "シミュレータのキャッシュ", "Devices": "シミュレータのデータ", "avd": "Android エミュレータ",
        "com.docker.docker": "Docker のデータ", "_cacache": "npm のキャッシュ",
        "caches": "Gradle のキャッシュ", "registry": "Cargo のクレート", ".cache": "ツールのキャッシュ",
    ]

    private static func touched(_ node: DirNode) -> Int64 {
        let parent = node.parent
        return max(parent?.ownModified ?? node.modified,
                   parent?.children.filter { $0 !== node }.map(\.modified).max() ?? 0)
    }

    public static func artifacts(_ tree: DirNode, rules: SafetyRules,
                                 minimum: Int64 = 10_000_000) -> [DeveloperArtifact] {
        var result: [DeveloperArtifact] = []
        tree.walk { node in
            guard node.parent == nil || SafetyRules.developerNames.contains(node.name),
                  let verdict = rules.developerArtifact(Paths.display(node.path)) else { return true }
            if node.size >= minimum {
                result.append(DeveloperArtifact(path: node.path, size: node.size, touched: touched(node),
                                                verdict: verdict))
            }
            return false
        }
        return result.sorted { $0.size > $1.size }
    }

    /// 消せる候補。大きい順で、minimum に満たないものは出さない
    public static func candidates(_ tree: DirNode, rules: SafetyRules, now: Date = Date(),
                                  minimum: Int64 = 100_000_000,
                                  exists: (String) -> Bool = { _ in true }) -> [Candidate] {
        let time = Int64(now.timeIntervalSince1970)
        var found: [String: Candidate] = [:]
        func add(_ id: String, _ title: String, _ detail: String, _ level: Safety, _ path: String, _ size: Int64) {
            guard exists(path) else { return }
            found[id, default: Candidate(id: id, title: title, detail: detail, level: level)].add(path, size)
        }

        // 丸ごとではなく中身を消す場所
        let contents = [rules.home + "/Library/Caches": ("ユーザーのキャッシュ", "caches"),
                        rules.home + "/Library/Logs": ("ログ", "logs")]
        let names = SafetyRules.developerNames.union(["Caches", "Logs", "Downloads"])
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
            if path == rules.home + "/Downloads" {
                for item in Items.children(of: node, listFiles: true)
                where item.kind != .rest && item.modified > 0 && time - item.modified > oldDownloadAge {
                    add("downloads", "古いダウンロード", "1年以上前のもの", .caution, item.path, item.size)
                }
                return false
            }
            guard let verdict = rules.developerArtifact(path) else { return true }
            let name = (path as NSString).lastPathComponent
            if ["node_modules", "target", ".build", "build", ".venv"].contains(name) {
                if time - touched(node) > staleAge {
                    add("stale:" + name, name, "半年以上触っていないプロジェクト", verdict.level, node.path, node.size)
                }
            } else {
                add(node.path, titles[name] ?? name, path, verdict.level, node.path, node.size)
            }
            return false
        }
        return found.values.filter { $0.size >= minimum && $0.level != .protected }
            .sorted { ($0.size, $1.id) > ($1.size, $0.id) }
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
