import Foundation

public enum Safety: String, Sendable, CaseIterable, Codable {
    case regenerable = "再生成される"
    case caution = "要確認"
    case protected = "触らない"
    case unknown = "不明"
}

public struct Verdict: Sendable {
    public var level: Safety
    public var reason: String
    /// 一覧に出す名前。nil ならフォルダ名
    public var title: String? = nil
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
         "/private/var/db", "/private/var/vm", "/private/etc", "/Library/Keychains", "/Library/Apple",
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
        var marked: RuleDefinition?
        while folder.count > 1 {
            if let rule = ruleDefinitions.first(where: { matches($0, folder) }) {
                // 中身の目印だけのルールは、上が「再生成される」なら(キャッシュの中の取得物など)そちらに従う
                if rule.marker != nil {
                    marked = marked ?? rule
                } else if let marked {
                    return rule.level == .regenerable ? rule : marked
                } else {
                    return rule
                }
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
        if let marked { return marked }
        // ホーム直下の隠しフォルダは、道具の設定とデータの置き場所
        if path.hasPrefix(home + "/.") {
            return RuleDefinition(path: "", level: .caution, reason: "道具の設定やデータが入る隠しフォルダです")
        }
        return nil
    }

    /// folder そのものがルールに該当するか
    private func matches(_ rule: RuleDefinition, _ folder: String) -> Bool {
        if let marker = rule.marker { return folder != home && exists(folder + "/" + marker) }
        if rule.path.hasPrefix("~") { return expand(rule.path) == folder }
        if rule.path.hasPrefix("/") { return rule.path == folder }
        if rule.path.hasPrefix("*/") { return folder.hasSuffix(String(rule.path.dropFirst())) }
        guard (folder as NSString).lastPathComponent == rule.path else { return false }
        let parent = (folder as NSString).deletingLastPathComponent
        return rule.siblings.contains { exists(parent + "/" + $0) }
    }

    /// developerArtifact が該当し得るフォルダ名。全フォルダを調べる時に、先に名前で絞るために使う
    static let developerNames = Set(ruleDefinitions.filter(\.developer).map {
        ($0.path as NSString).lastPathComponent
    })

    /// 概要の候補に出す、開発で溜まるフォルダそのもの(中の項目は含まない)。
    /// 全フォルダに対して呼ぶので、親は辿らない
    public func developerArtifact(_ path: String) -> Verdict? {
        guard let rule = ruleDefinitions.first(where: { $0.developer && matches($0, path) }),
              verdict(for: path).level != .protected else { return nil }
        return Verdict(level: rule.level, reason: rule.reason, title: rule.title)
    }

    public func isCache(_ path: String) -> Bool {
        path.contains("/Caches") || path.contains("/.cache") || path.contains("/_cacache")
    }

    public func isLogOrTemporary(_ path: String) -> Bool {
        path.contains("/Logs") || path.hasPrefix("/private/tmp") || path.hasPrefix("/private/var/log")
            || path.hasPrefix("/private/var/folders")
    }
}
