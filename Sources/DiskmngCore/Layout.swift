import CoreGraphics
import Foundation

/// 図とリストに出す1項目
public struct Item: Sendable, Identifiable {
    public enum Kind: Sendable { case folder, file, rest }
    public var id: String
    public var path: String
    public var name: String
    public var size: Int64
    public var modified: Int64
    public var kind: Kind
    public var node: DirNode?

    public init(id: String, path: String, name: String, size: Int64, modified: Int64, kind: Kind,
                node: DirNode? = nil) {
        self.id = id
        self.path = path
        self.name = name
        self.size = size
        self.modified = modified
        self.kind = kind
        self.node = node
    }
}

public enum Items {
    /// フォルダ直下の項目を大きい順に返す。ファイルはその場で読む
    public static func children(of node: DirNode, listFiles: Bool) -> [Item] {
        let base = node.path.hasSuffix("/") ? node.path : node.path + "/"
        var result = node.children.map {
            Item(id: base + $0.name, path: base + $0.name, name: $0.name, size: $0.size,
                 modified: $0.modified, kind: .folder, node: $0)
        }
        var files: [Item] = []
        if listFiles, let entries = Listing.entries(at: node.path) {
            files = entries.filter { !$0.isDirectory }.map {
                Item(id: base + $0.name, path: base + $0.name, name: $0.name, size: $0.allocatedSize,
                     modified: $0.modified, kind: .file)
            }
        } else {
            let big = node.bigFiles + node.countedLinks.filter { $0.size >= 50_000_000 }
                .map { BigFile(name: $0.name, size: $0.size, modified: $0.modified) }
            files = big.map {
                Item(id: base + $0.name, path: base + $0.name, name: $0.name, size: $0.size,
                     modified: $0.modified, kind: .file)
            }
            let rest = node.fileSize - big.reduce(0) { $0 + $1.size }
            if rest > 0 {
                files.append(Item(id: base + "\u{0}rest", path: node.path, name: "その他のファイル",
                                  size: rest, modified: node.ownModified, kind: .rest))
            }
        }
        result += files
        return result.sorted { $0.size > $1.size }
    }

    /// まとめた行の ID に付ける印。ファイル名には使えない文字なので、本物のパスと重ならない
    private static let mark = "/\u{0}"

    /// 大きい順に limit 個までにし、残りを1行にまとめる
    public static func limited(_ items: [Item], in folder: String, to limit: Int) -> [Item] {
        guard items.count > limit else { return items }
        let rest = items.dropFirst(limit), base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return items.prefix(limit) + [Item(id: base + mark + "more", path: folder,
                                           name: "ほか \(rest.count.formatted())項目",
                                           size: rest.reduce(0) { $0 + $1.size }, modified: 0, kind: .rest)]
    }

    /// まとめた行の ID なら、そのフォルダのパス。この ID をディスクのパスとして使うと、
    /// 印の所で切れて親のフォルダを指してしまう
    public static func summarized(by id: String) -> String? {
        guard let range = id.range(of: mark, options: .literal) else { return nil }
        let folder = String(id[..<range.lowerBound])
        return folder.isEmpty ? "/" : folder
    }
}

public enum Treemap {
    /// squarified treemap。values は大きい順を想定する
    public static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let areas = values.map { $0 / total * Double(rect.width * rect.height) }
        var free = rect
        var start = 0

        func worst(_ row: ArraySlice<Double>, side: Double) -> Double {
            let sum = row.reduce(0, +)
            guard sum > 0, let low = row.min(), let high = row.max(), low > 0 else { return .infinity }
            return max(side * side * high / (sum * sum), sum * sum / (side * side * low))
        }

        while start < areas.count, areas[start] > 0 {
            let side = Double(min(free.width, free.height))
            guard side > 0 else { break }
            var end = start + 1
            while end < areas.count, areas[end] > 0,
                  worst(areas[start...end], side: side) <= worst(areas[start..<end], side: side) {
                end += 1
            }
            let thickness = areas[start..<end].reduce(0, +) / side
            var offset = 0.0
            let vertical = free.width >= free.height
            for index in start..<end {
                let length = areas[index] / thickness
                result[index] = vertical
                    ? CGRect(x: free.minX, y: free.minY + offset, width: thickness, height: length)
                    : CGRect(x: free.minX + offset, y: free.minY, width: length, height: thickness)
                offset += length
            }
            if vertical {
                free = CGRect(x: free.minX + thickness, y: free.minY,
                              width: max(0, free.width - thickness), height: free.height)
            } else {
                free = CGRect(x: free.minX, y: free.minY + thickness,
                              width: free.width, height: max(0, free.height - thickness))
            }
            start = end
        }
        return result
    }
}

public struct Arc: Sendable {
    public var item: Item
    public var depth: Int
    /// 0…1 の割合で表した開始と終了
    public var start: Double
    public var end: Double
}

public enum Sunburst {
    public static func layout(_ node: DirNode, depth maximum: Int = 4, minimum: Double = 0.004) -> [Arc] {
        var result: [Arc] = []
        let total = Double(node.size)
        guard total > 0 else { return result }
        func add(_ node: DirNode, depth: Int, start: Double) {
            var position = start
            for item in Items.children(of: node, listFiles: false) {
                let share = Double(item.size) / total
                if share < minimum { continue }
                result.append(Arc(item: item, depth: depth, start: position, end: position + share))
                if let child = item.node, depth + 1 < maximum {
                    add(child, depth: depth + 1, start: position)
                }
                position += share
            }
        }
        add(node, depth: 0, start: 0)
        return result
    }

    /// 扇形の真ん中に横書きで置く枠が、はみ出さずに収まるか。角度は12時を0として時計回りの 0…1
    public static func fits(_ size: CGSize, start: Double, end: Double, inner: Double, outer: Double) -> Bool {
        let angle = (start + end) * .pi, middle = (inner + outer) / 2
        let x = sin(angle) * middle, y = -cos(angle) * middle
        let width = size.width / 2, height = size.height / 2
        // 枠の中で中心に一番近い点が、内側の円より外にある
        guard hypot(max(0, abs(x) - width), max(0, abs(y) - height)) >= inner else { return false }
        return [(-width, -height), (width, -height), (-width, height), (width, height)].allSatisfy { dx, dy in
            let px = x + dx, py = y + dy
            var turn = atan2(px, -py) / (2 * .pi)
            if turn < 0 { turn += 1 }
            return hypot(px, py) <= outer && (end - start > 0.999 || turn >= start && turn <= end)
        }
    }

    /// 収まる長さまで縮めた名前。3文字も残らなければ出さない
    public static func label(_ name: String, fits: (String) -> Bool) -> String? {
        if fits(name) { return name }
        var low = 3, high = name.count - 1, found: String?
        while low <= high {
            let count = (low + high) / 2, short = name.prefix(count) + "…"
            if fits(String(short)) {
                found = String(short)
                low = count + 1
            } else {
                high = count - 1
            }
        }
        return found
    }
}
