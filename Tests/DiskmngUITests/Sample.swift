import Foundation
@testable import DiskmngCore
@testable import DiskmngUI

/// 設定をメモリの上だけに置く。本物の UserDefaults は読み書きしない
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// 固定の見本。ディスクにない場所を指すので、実機の中身は混ざらない
enum Sample {
    static let root = "/diskmng-sample"
    private static let names = ["Library", "Developer", "Movies", "Projects", "Caches", "node_modules",
                                "Downloads", "Pictures", "Music", "Documents", ".build", "Models",
                                "Archives", "Virtual Machines", "Logs", "Backups"]

    /// 各階層に16個。2番目と3番目のフォルダは6段まで中身がある
    static func tree() -> DirNode {
        let root = DirNode(name: Self.root)
        func fill(_ folder: DirNode, depth: Int) {
            for (index, name) in names.enumerated() {
                let child = DirNode(name: name, parent: folder)
                let size = Int64(40_000_000_000) >> min(index, 8)
                child.ownSize = size / Int64(depth + 1)
                child.ownModified = 1_700_000_000 - Int64(index) * 86_400
                child.bigFiles = [BigFile(name: "disk-\(index).img", size: child.ownSize / 2,
                                          modified: child.ownModified)]
                child.ownFiles = 3
                folder.children.append(child)
                if depth < 5, index == 1 || index == 2 { fill(child, depth: depth + 1) }
            }
        }
        fill(root, depth: 0)
        root.aggregate()
        return root
    }

    /// sample の下の絶対パス
    static func path(_ parts: String...) -> String { ([root] + parts).joined(separator: "/") }

    @MainActor static func model() -> AppModel {
        let model = AppModel(defaults: MemoryDefaults(suiteName: nil)!, store: nil)
        model.root = root
        model.hasStarted = true
        model.trashSize = 1_200_000_000
        model.show(tree())
        var volume = VolumeInfo(path: "/")
        volume?.total = 1_000_000_000_000
        volume?.free = 180_000_000_000
        model.volume = volume
        return model
    }
}
