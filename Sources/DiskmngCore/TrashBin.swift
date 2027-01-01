import Foundation

/// 利用者のゴミ箱。フルディスクアクセスがないと中を読めない
public struct TrashBin: Sendable {
    public let path: String

    public init(path: String = NSHomeDirectory() + "/.Trash") { self.path = path }

    private var names: [String]? {
        Listing.entries(at: path)?.map(\.name).filter { $0 != ".DS_Store" }
    }

    /// 中身の合計。空なら 0、読めない場合は nil
    public func size() -> Int64? {
        guard let names else { return nil }
        return names.isEmpty ? 0 : AppCatalog.folderSize(path)
    }

    /// 中身を完全に削除する。消せなかったものの名前を返す。読めない場合は nil
    public func empty() -> [String]? {
        guard let names else { return nil }
        return names.filter { name in
            (try? FileManager.default.removeItem(atPath: path + "/" + name)) == nil
        }
    }

    public func contains(_ other: String) -> Bool {
        let display = Paths.display(other)
        return display == path || display.hasPrefix(path + "/")
    }
}
