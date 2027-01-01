import Foundation

/// 大きいファイルの種類。拡張子から決める
public enum FileKind: String, Sendable, CaseIterable {
    case model = "AIモデル", disk = "ディスクイメージ", video = "動画", archive = "圧縮ファイル"
    case media = "画像・音声", other = "その他"

    public init(name: String) {
        self = switch (name as NSString).pathExtension.lowercased() {
        case "gguf", "ggml", "safetensors", "ckpt", "pt", "pth", "onnx", "mlmodel", "mlpackage": .model
        case "img", "raw", "qcow2", "dmg", "iso", "vmdk", "vdi", "vhd", "vhdx", "sparseimage": .disk
        case "mov", "mp4", "m4v", "webm", "mkv", "avi", "mts", "wmv": .video
        case "zip", "gz", "tgz", "tar", "xz", "bz2", "zst", "7z", "rar", "pkg", "xip", "jar", "ipa", "apk": .archive
        case "png", "jpg", "jpeg", "heic", "tif", "tiff", "psd", "wav", "aif", "aiff", "flac", "mp3", "m4a": .media
        default: .other
        }
    }
}

/// 大きなファイルの一覧の1行。分割されたファイルは1行にまとめる
public struct LargeFile: Sendable, Identifiable, Hashable {
    public var title: String
    public var folder: String
    public var paths: [String]
    public var size: Int64
    public var modified: Int64
    public var kind: FileKind
    public var id: String { paths[0] }

    /// 「名前-00001-of-00004.拡張子」を、同じフォルダの中でまとめる。一部だけ消すと使えなくなるため。
    /// 小さくて一覧に入らなかった分も、size で調べて加える。大きい順に返す
    public static func group(_ items: [Item], size: (String) -> Int64?) -> [LargeFile] {
        var result: [LargeFile] = []
        var groups: [String: Int] = [:]
        for item in items {
            let folder = (item.path as NSString).deletingLastPathComponent
            guard let match = item.name.wholeMatch(of: /(.+)-(\d{5})-of-(\d{5})\.(\w+)/),
                  let count = Int(match.3), 2...1000 ~= count else {
                result.append(LargeFile(title: item.name, folder: folder, paths: [item.path], size: item.size,
                                        modified: item.modified, kind: FileKind(name: item.name)))
                continue
            }
            let key = "\(folder)/\(match.1)|\(match.3).\(match.4)"
            if let index = groups[key] {
                result[index].modified = max(result[index].modified, item.modified)
                continue
            }
            groups[key] = result.count
            var paths: [String] = [], total: Int64 = 0
            for number in 1...count {
                let path = folder + "/" + String(format: "%@-%05d-of-%@.%@", String(match.1), number,
                                                 String(match.3), String(match.4))
                if let bytes = path == item.path ? item.size : size(path) {
                    paths.append(path)
                    total += bytes
                }
            }
            // 「model」のような名前だけでは何か分からないので、フォルダの名前を使う
            let title = match.1 == "model" ? (folder as NSString).lastPathComponent : String(match.1)
            result.append(LargeFile(title: title, folder: folder, paths: paths, size: total,
                                    modified: item.modified, kind: FileKind(name: item.name)))
        }
        return result.sorted { $0.size > $1.size }
    }
}
