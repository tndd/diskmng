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
        if let rule = match(path)?.rule { return Verdict(level: rule.level, reason: rule.reason) }
        return Verdict(level: .unknown, reason: "該当するルールがありません")
    }

    /// path かその親に該当する、一番深いルール
    private func match(_ path: String) -> (rule: RuleDefinition, folder: String)? {
        var folder = path
        while folder.count > 1 {
            let name = (folder as NSString).lastPathComponent
            let parent = (folder as NSString).deletingLastPathComponent
            for rule in ruleDefinitions {
                if rule.path.hasPrefix("~") {
                    if expand(rule.path) == folder { return (rule, folder) }
                } else if rule.path == name, rule.siblings.contains(where: { exists(parent + "/" + $0) }) {
                    return (rule, folder)
                }
            }
            folder = parent
        }
        return nil
    }

    /// 開発者向けの一覧に出すフォルダそのもの(中の項目は含まない)
    public func developerArtifact(_ path: String) -> Verdict? {
        guard let found = match(path), found.folder == path, found.rule.developer,
              verdict(for: path).level != .protected else { return nil }
        return Verdict(level: found.rule.level, reason: found.rule.reason)
    }

    public func isCache(_ path: String) -> Bool {
        path.contains("/Caches") || path.contains("/.cache") || path.contains("/_cacache")
    }

    public func isLogOrTemporary(_ path: String) -> Bool {
        path.contains("/Logs") || path.hasPrefix("/private/tmp") || path.hasPrefix("/private/var/log")
            || path.hasPrefix("/private/var/folders")
    }
}
