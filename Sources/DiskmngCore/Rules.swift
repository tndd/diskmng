import Foundation

public enum Safety: String, Sendable, CaseIterable {
    case regenerable = "再生成される"
    case caution = "要確認"
    case protected = "触らない"
    case unknown = "不明"
}

public struct Verdict: Sendable {
    public var level: Safety
    public var reason: String
}

public struct SafetyRules: Sendable {
    public let home: String
    private let exists: @Sendable (String) -> Bool

    public init(home: String = NSHomeDirectory(),
                exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.home = home
        self.exists = exists
    }

    private func expand(_ path: String) -> String {
        path.hasPrefix("~") ? home + path.dropFirst() : path
    }

    private static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    /// 中身も含めて削除できない場所
    private var protectedTrees: [String] {
        ["/System", "/bin", "/sbin", "/usr/bin", "/usr/lib", "/usr/libexec", "/usr/sbin", "/usr/share",
         "/private/var/db", "/private/etc", "/Library/Keychains", "/Library/Apple",
         home + "/Library/Keychains", home + "/Library/Mobile Documents"]
    }

    /// そのもの自体は削除できないが、中の項目は個別に判定する場所
    private var protectedFolders: [String] {
        ["/", "/Applications", "/Library", "/Users", "/private", "/private/var", "/usr", "/opt", "/Volumes",
         home, home + "/Library", home + "/Documents", home + "/Desktop", home + "/Downloads",
         home + "/Pictures", home + "/Movies", home + "/Music", home + "/Library/Application Support",
         home + "/Library/Containers", home + "/Library/Group Containers", home + "/Library/Preferences",
         home + "/Library/Developer"]
    }

    public func verdict(for path: String) -> Verdict {
        if path.split(separator: "/").contains(where: { $0.hasSuffix(".photoslibrary") }) {
            return Verdict(level: .protected, reason: "写真ライブラリです")
        }
        if protectedTrees.contains(where: { Self.isInside(path, $0) }) {
            return Verdict(level: .protected, reason: "システムや鍵などの本体データです")
        }
        if protectedFolders.contains(path) {
            return Verdict(level: .protected, reason: "丸ごと削除してはいけないフォルダです")
        }
        if let rule = match(path) { return Verdict(level: rule.level, reason: rule.reason) }
        return Verdict(level: .unknown, reason: "該当するルールがありません")
    }

    /// path かその親に該当する、一番深いルール
    private func match(_ path: String) -> RuleDefinition? {
        var folder = path
        while folder.count > 1 {
            let name = (folder as NSString).lastPathComponent
            let parent = (folder as NSString).deletingLastPathComponent
            for rule in ruleDefinitions {
                if rule.path.hasPrefix("~") {
                    if expand(rule.path) == folder { return rule }
                } else if rule.path == name, rule.siblings.contains(where: { exists(parent + "/" + $0) }) {
                    return rule
                }
            }
            folder = parent
        }
        return nil
    }

    /// developerArtifact が該当し得るフォルダ名。全フォルダを調べる時に、先に名前で絞るために使う
    static let developerNames = Set(ruleDefinitions.filter(\.developer).map {
        ($0.path as NSString).lastPathComponent
    })

    /// 開発者向けの一覧に出すフォルダそのもの(中の項目は含まない)。
    /// 全フォルダに対して呼ぶので、親は辿らない
    public func developerArtifact(_ path: String) -> Verdict? {
        let name = (path as NSString).lastPathComponent
        for rule in ruleDefinitions where rule.developer {
            if rule.path.hasPrefix("~") {
                guard expand(rule.path) == path else { continue }
            } else {
                guard rule.path == name else { continue }
                let parent = (path as NSString).deletingLastPathComponent
                guard rule.siblings.contains(where: { exists(parent + "/" + $0) }) else { continue }
            }
            guard verdict(for: path).level != .protected else { return nil }
            return Verdict(level: rule.level, reason: rule.reason)
        }
        return nil
    }

    public func isCache(_ path: String) -> Bool {
        path.contains("/Caches") || path.contains("/.cache") || path.contains("/_cacache")
    }

    public func isLogOrTemporary(_ path: String) -> Bool {
        path.contains("/Logs") || path.hasPrefix("/private/tmp") || path.hasPrefix("/private/var/log")
            || path.hasPrefix("/private/var/folders")
    }
}
