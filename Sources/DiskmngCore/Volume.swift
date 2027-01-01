import Darwin
import Foundation

public struct VolumeInfo: Sendable {
    public var mountPoint: String
    public var total: Int64
    public var free: Int64
    public var used: Int64 { total - free }
    public var device: Int32

    public init?(path: String) {
        var fs = statfs()
        var st = stat()
        guard statfs(path, &fs) == 0, stat(path, &st) == 0 else { return nil }
        mountPoint = withUnsafeBytes(of: &fs.f_mntonname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        total = Int64(fs.f_blocks) * Int64(fs.f_bsize)
        free = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        device = st.st_dev
    }

    /// FSEvents が使う、ボリュームのルートからの相対パス
    public func relativePath(of path: String) -> String {
        var relative = path
        if mountPoint != "/", path == mountPoint || path.hasPrefix(mountPoint + "/") {
            relative = String(path.dropFirst(mountPoint.count))
        }
        return String(relative.drop { $0 == "/" })
    }
}

public enum Paths {
    public static let dataVolume = "/System/Volumes/Data"

    /// 画面表示と判定に使うパス(データボリュームの接頭辞を外す)
    public static func display(_ path: String) -> String {
        if path == dataVolume { return "/" }
        if path.hasPrefix(dataVolume + "/") { return String(path.dropFirst(dataVolume.count)) }
        return path
    }

    /// 読みやすいように、ホームを「~」にした表示用のパス
    public static func short(_ path: String, home: String = NSHomeDirectory()) -> String {
        let path = display(path)
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// それだけでは何か分からないフォルダ名。数字だけの名前も同じ扱いにする
    private static let vague: Set<String> = [
        "debug", "release", "build", ".build", "target", "dist", "out", "deps", "snapshots", "default_boot", "data",
        "Data", "Library", "Caches", "Cache", "cache", "caches", "tmp", "files", "objects", "node_modules",
        "Application Support", "arm64-apple-macosx", "incremental", "blobs",
    ]

    /// 一覧に出す名前。「debug」のような名前は、何のものか分かる親の名前にする
    public static func label(_ path: String) -> String {
        let parts = display(path).split(separator: "/").map(String.init)
        // 利用者のフォルダより上までは遡らない
        let floor = parts.first == "Users" ? 2 : 0
        let clear = parts.indices.last { index in
            index >= floor && !vague.contains(parts[index]) && !parts[index].allSatisfy(\.isNumber)
        }
        return clear.map { parts[$0] } ?? parts.last ?? "/"
    }
}
