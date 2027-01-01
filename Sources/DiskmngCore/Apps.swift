import CoreServices
import Foundation

public struct AppInfo: Sendable, Identifiable, Hashable, Codable {
    public var path: String
    public var name: String
    public var bundleID: String
    public var size: Int64
    public var lastUsed: Date?
    public var id: String { path }
    /// macOS に含まれるアプリは削除の対象にしない
    public var isSystem: Bool { bundleID.hasPrefix("com.apple.") }
}

public struct RelatedFile: Sendable, Identifiable, Hashable {
    public enum Confidence: String, Sendable {
        case exact = "ID が一致"
        case prefix = "ID が前方一致"
        case shared = "他のアプリと共有の可能性"
        case name = "名前だけ一致"
    }
    public var path: String
    public var confidence: Confidence
    public var size: Int64 = 0
    public var id: String { path }
    /// 初期状態で選択するのは ID の完全一致だけ
    public var preselected: Bool { confidence == .exact }
}

public struct AppCatalog: Sendable {
    public let home: String
    public let applicationFolders: [String]
    public let libraries: [String]

    public init(home: String = NSHomeDirectory(), applicationFolders: [String]? = nil, libraries: [String]? = nil) {
        self.home = home
        self.applicationFolders = applicationFolders
            ?? ["/Applications", "/Applications/Utilities", home + "/Applications"]
        self.libraries = libraries ?? [home + "/Library", "/Library"]
    }

    static let locations = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers",
                            "Logs", "Saved Application State", "LaunchAgents", "HTTPStorages", "WebKit"]

    public static func folderSize(_ path: String) -> Int64 {
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }
        guard st.st_mode & S_IFMT == S_IFDIR, let scanner = DiskScanner(root: path, options: ScanOptions(threads: 4))
        else { return Int64(st.st_blocks) * 512 }
        let node = DirNode(name: path)
        scanner.scan(node)
        return node.size
    }

    private func bundle(at path: String) -> (path: String, name: String, bundleID: String)? {
        guard path.hasSuffix(".app"), let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
        return (path, String((path as NSString).lastPathComponent.dropLast(4)), bundleID)
    }

    private func bundles(in folder: String) -> [(path: String, name: String, bundleID: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.compactMap { bundle(at: folder + "/" + $0) }
    }

    /// アプリ1つの情報。アプリでなければ nil
    public func app(at path: String) -> AppInfo? {
        bundle(at: path).map { bundle in
            let item = MDItemCreate(nil, bundle.path as CFString)
            let lastUsed = item.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            return AppInfo(path: bundle.path, name: bundle.name, bundleID: bundle.bundleID,
                           size: Self.folderSize(bundle.path), lastUsed: lastUsed)
        }
    }

    public func apps() -> [AppInfo] {
        applicationFolders.flatMap { bundles(in: $0) }.compactMap { app(at: $0.path) }
    }

    static func confidence(entry: String, location: String, bundleID: String, name: String) -> RelatedFile.Confidence? {
        let id = bundleID.lowercased()
        var stem = entry.lowercased()
        for suffix in [".plist", ".savedstate", ".binarycookies"] where stem.hasSuffix(suffix) {
            stem.removeLast(suffix.count)
        }
        if location == "Group Containers" {
            return stem == id || stem.hasSuffix("." + id) || stem.hasSuffix("." + id + ".group") ? .shared : nil
        }
        if stem == id { return .exact }
        if stem.hasPrefix(id + ".") { return .prefix }
        if stem == name.lowercased() { return .name }
        return nil
    }

    public func relatedFiles(for app: AppInfo) -> [RelatedFile] {
        var result: [RelatedFile] = []
        for library in libraries {
            for location in Self.locations {
                let folder = library + "/" + location
                for entry in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                    guard let confidence = Self.confidence(
                        entry: entry, location: location, bundleID: app.bundleID, name: app.name) else { continue }
                    let path = folder + "/" + entry
                    result.append(RelatedFile(path: path, confidence: confidence, size: Self.folderSize(path)))
                }
            }
        }
        return result.sorted { $0.size > $1.size }
    }

    /// 入っているアプリと、その中の拡張などのバンドル ID
    public func installedIDs() -> Set<String> {
        var ids = Set<String>()
        for folder in applicationFolders + ["/System/Applications", "/System/Applications/Utilities"] {
            for bundle in bundles(in: folder) {
                ids.insert(bundle.bundleID.lowercased())
                for inner in ["Contents/PlugIns", "Contents/XPCServices", "Contents/Library/LoginItems"] {
                    let path = bundle.path + "/" + inner
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
                        let plist = path + "/" + name + "/Contents/Info.plist"
                        if let info = NSDictionary(contentsOfFile: plist),
                           let id = info["CFBundleIdentifier"] as? String {
                            ids.insert(id.lowercased())
                        }
                    }
                }
            }
        }
        return ids
    }

    /// "com.example.app" の形の名前だけを持ち主の判定に使う
    static func bundleID(fromEntry entry: String) -> String? {
        var stem = entry
        for suffix in [".plist", ".savedState", ".binarycookies"] where stem.hasSuffix(suffix) {
            stem.removeLast(suffix.count)
        }
        let parts = stem.split(separator: ".")
        guard parts.count >= 3, ["com", "org", "net", "io", "dev", "app", "jp", "co", "me"].contains(parts[0].lowercased())
        else { return nil }
        return stem.lowercased()
    }

    static func isOwned(_ id: String, installed: Set<String>) -> Bool {
        if id.hasPrefix("com.apple.") || installed.contains(id) { return true }
        // 同じ開発元の補助プロセスは持ち主ありとみなす
        let vendor = id.split(separator: ".").prefix(2).joined(separator: ".") + "."
        return installed.contains { $0.hasPrefix(vendor) }
    }

    /// 対応するアプリが見つからない置き土産
    public func leftovers(installed: Set<String>,
                          isRegistered: (String) -> Bool = { _ in false }) -> [RelatedFile] {
        var result: [RelatedFile] = []
        for location in Self.locations where location != "Group Containers" {
            let folder = home + "/Library/" + location
            for entry in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                guard let id = Self.bundleID(fromEntry: entry),
                      !Self.isOwned(id, installed: installed), !isRegistered(id) else { continue }
                let path = folder + "/" + entry
                result.append(RelatedFile(path: path, confidence: .prefix, size: Self.folderSize(path)))
            }
        }
        return result.sorted { $0.size > $1.size }
    }

    /// パスがどのアプリのデータかを推定する
    public static func ownerID(of path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let library = parts.firstIndex(of: "Library"), parts.count > library + 2,
              locations.contains(parts[library + 1]) else { return nil }
        return bundleID(fromEntry: parts[library + 2])
    }
}
