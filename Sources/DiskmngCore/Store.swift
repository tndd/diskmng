import Foundation
import SQLite3

public struct Snapshot: Sendable, Hashable {
    public var id: Int64 = 0
    public var root: String
    public var time: Date
    public var uuid: String
    public var eventID: UInt64
    public var used: Int64
    public var fullScanTime: Date
}

public struct StoreError: Error, CustomStringConvertible {
    public var description: String
}

/// 記録の保存先(SQLite)。1つのスレッドから順番に使う
public final class Store: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let url: URL
    /// 記録全体の大きさの上限
    public var sizeLimit: Int64 = 200_000_000

    /// 履歴として残すフォルダの最小サイズと、記録し直す最小の変化量
    private let historyMinimum: Int64 = 10_000_000
    private let historyDelta: Int64 = 1_000_000

    /// DISKMNG_STORE で変えられる。手元で試す時に、普段の記録を使わないため
    public static var defaultDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["DISKMNG_STORE"] { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("diskmng")
    }

    public init(directory: URL = Store.defaultDirectory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("diskmng.sqlite")
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw StoreError(description: "記録を開けません") }
        try exec("""
        PRAGMA busy_timeout=5000;
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS snapshots(id INTEGER PRIMARY KEY, root TEXT, time REAL, uuid TEXT,
          event_id INTEGER, used INTEGER, full_time REAL);
        CREATE TABLE IF NOT EXISTS dirs(root TEXT, id INTEGER, parent INTEGER, name TEXT, size INTEGER,
          files INTEGER, recent INTEGER, modified INTEGER, unreadable INTEGER, PRIMARY KEY(root, id));
        CREATE TABLE IF NOT EXISTS big_files(root TEXT, dir INTEGER, name TEXT, size INTEGER, modified INTEGER);
        CREATE TABLE IF NOT EXISTS dir_history(snapshot INTEGER, path TEXT, size INTEGER,
          PRIMARY KEY(snapshot, path)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS removals(time REAL, path TEXT, size INTEGER);
        CREATE TABLE IF NOT EXISTS links(root TEXT, dir INTEGER, name TEXT, inode INTEGER, size INTEGER,
          modified INTEGER, recent INTEGER);
        CREATE TABLE IF NOT EXISTS usage(time REAL, used INTEGER);
        """)
        try migrate()
    }

    deinit { sqlite3_close(db) }

    /// 版1: ハードリンクを分けて記録する。古い記録は差分更新に使えないので、次は全体を走査する
    private func migrate() throws {
        var version: Int32 = 0
        try query("PRAGMA user_version") { version = sqlite3_column_int($0, 0) }
        if version < 1 {
            try exec("ALTER TABLE dirs ADD COLUMN inodes BLOB; UPDATE snapshots SET full_time=0; PRAGMA user_version=1")
        }
        // 版2: 作成日ごとの合計を記録する。今の木にはないので、次は全体を走査する
        if version < 2 {
            try exec("ALTER TABLE dirs ADD COLUMN created BLOB; UPDATE snapshots SET full_time=0; PRAGMA user_version=2")
        }
    }

    // MARK: - SQL の薄いラッパー

    private enum Value {
        case int(Int64), real(Double), text(String), blob(Data)
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw StoreError(description: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw StoreError(description: String(cString: sqlite3_errmsg(db)))
        }
        return statement
    }

    private func bind(_ statement: OpaquePointer, _ values: [Value]) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .int(let v): sqlite3_bind_int64(statement, index, v)
            case .real(let v): sqlite3_bind_double(statement, index, v)
            case .text(let v): sqlite3_bind_text(statement, index, v, -1, transient)
            case .blob(let v):
                _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
            }
        }
    }

    private func step(_ statement: OpaquePointer, _ values: [Value]) throws {
        sqlite3_reset(statement)
        bind(statement, values)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError(description: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func run(_ sql: String, _ values: [Value] = []) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        try step(statement, values)
    }

    private func query(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) -> Void) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    // MARK: - 記録

    public func snapshots(root: String) throws -> [Snapshot] {
        lock.lock()
        defer { lock.unlock() }
        var result: [Snapshot] = []
        try query("SELECT id,time,uuid,event_id,used,full_time FROM snapshots WHERE root=? ORDER BY time",
                  [.text(root)]) { s in
            result.append(Snapshot(
                id: sqlite3_column_int64(s, 0), root: root,
                time: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), uuid: text(s, 2),
                eventID: UInt64(bitPattern: sqlite3_column_int64(s, 3)), used: sqlite3_column_int64(s, 4),
                fullScanTime: Date(timeIntervalSince1970: sqlite3_column_double(s, 5))))
        }
        return result
    }

    public func loadTree(root: String) throws -> DirNode? {
        lock.lock()
        defer { lock.unlock() }
        // 番号で直接引けるように、配列に置く
        var last: Int64 = 0
        try query("SELECT MAX(id) FROM dirs WHERE root=?", [.text(root)]) { last = sqlite3_column_int64($0, 0) }
        var nodes = [DirNode?](repeating: nil, count: Int(last) + 1)
        func node(_ id: Int64) -> DirNode? { nodes.indices.contains(Int(id)) ? nodes[Int(id)] : nil }
        var top: DirNode?
        try query("SELECT id,parent,name,size,files,recent,modified,unreadable,inodes,created FROM dirs WHERE root=? ORDER BY id",
                  [.text(root)]) { s in
            let id = sqlite3_column_int64(s, 0), parent = node(sqlite3_column_int64(s, 1))
            let node = DirNode(name: text(s, 2), parent: parent)
            node.ownSize = sqlite3_column_int64(s, 3)
            node.ownFiles = Int(sqlite3_column_int64(s, 4))
            node.ownRecent = sqlite3_column_int64(s, 5)
            node.ownModified = sqlite3_column_int64(s, 6)
            node.unreadable = sqlite3_column_int(s, 7) != 0
            if let bytes = sqlite3_column_blob(s, 8) {
                let size = Int(sqlite3_column_bytes(s, 8))
                node.inodes = [UInt64](unsafeUninitializedCapacity: size / 8) { buffer, count in
                    memcpy(buffer.baseAddress!, bytes, size)
                    count = size / 8
                }
            }
            if let bytes = sqlite3_column_blob(s, 9) {
                let raw = UnsafeRawBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(s, 9)))
                node.created = stride(from: 0, to: raw.count, by: 16).map {
                    CreatedBytes(day: Int(raw.loadUnaligned(fromByteOffset: $0, as: Int64.self)),
                                 bytes: raw.loadUnaligned(fromByteOffset: $0 + 8, as: Int64.self))
                }
            }
            node.rowID = id
            node.dirty = false
            nodes[Int(id)] = node
            if let parent { parent.children.append(node) } else { top = node }
        }
        try query("SELECT dir,name,size,modified FROM big_files WHERE root=?", [.text(root)]) { s in
            node(sqlite3_column_int64(s, 0))?.bigFiles.append(BigFile(
                name: text(s, 1), size: sqlite3_column_int64(s, 2), modified: sqlite3_column_int64(s, 3)))
        }
        try query("SELECT dir,name,inode,size,modified,recent FROM links WHERE root=? ORDER BY rowid",
                  [.text(root)]) { s in
            node(sqlite3_column_int64(s, 0))?.links.append(LinkedFile(
                name: text(s, 1), inode: UInt64(bitPattern: sqlite3_column_int64(s, 2)),
                size: sqlite3_column_int64(s, 3), modified: sqlite3_column_int64(s, 4),
                recent: sqlite3_column_int(s, 5) != 0))
        }
        top?.savedAs = try lastSnapshot(root: root)
        top?.aggregate()
        return top
    }

    private func lastSnapshot(root: String) throws -> Int64 {
        var id: Int64 = 0
        try query("SELECT MAX(id) FROM snapshots WHERE root=?", [.text(root)]) { id = sqlite3_column_int64($0, 0) }
        return id
    }

    /// 走査結果と、その時点の履歴を保存する。
    /// incremental なら、前回の記録から変わったフォルダの行だけを書く。前回の記録を元にした木でなければ全部を書く
    @discardableResult
    public func save(_ tree: DirNode, snapshot: Snapshot, incremental: Bool = false) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let previous = try sizes(root: snapshot.root, at: nil)
        try exec("BEGIN IMMEDIATE")
        do {
            let partial = try incremental && tree.savedAs > 0 && tree.savedAs == lastSnapshot(root: snapshot.root)
            try run("INSERT INTO snapshots(root,time,uuid,event_id,used,full_time) VALUES(?,?,?,?,?,?)", [
                .text(snapshot.root), .real(snapshot.time.timeIntervalSince1970), .text(snapshot.uuid),
                .int(Int64(bitPattern: snapshot.eventID)), .int(snapshot.used),
                .real(snapshot.fullScanTime.timeIntervalSince1970),
            ])
            let id = sqlite3_last_insert_rowid(db)
            try write(tree, root: snapshot.root, partial: partial)
            try writeHistory(tree, snapshot: id, previous: previous)
            try exec("COMMIT")
            tree.savedAs = id
            return id
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// フォルダの行を書く。partial なら、消えた行を除き、変わった行だけを書き直す
    private func write(_ tree: DirNode, root: String, partial: Bool) throws {
        let key = Value.text(root)
        var next: Int64 = 0
        if partial {
            var saved: [Int64] = []
            try query("SELECT id FROM dirs WHERE root=?", [key]) { saved.append(sqlite3_column_int64($0, 0)) }
            next = saved.max() ?? 0
            var alive = [Bool](repeating: false, count: Int(next) + 1)
            var stale = Set<Int64>()
            tree.walk { node in
                guard node.rowID > 0 else { return true }
                alive[Int(node.rowID)] = true
                if node.dirty { stale.insert(node.rowID) }
                return true
            }
            stale.formUnion(saved.filter { !alive[Int($0)] })
            if !stale.isEmpty {
                // 下の2つの表には索引がないので、対象を一時的な表に入れて1回で消す
                try exec("CREATE TEMP TABLE IF NOT EXISTS stale(id INTEGER PRIMARY KEY); DELETE FROM stale")
                let insert = try prepare("INSERT INTO stale VALUES(?)")
                defer { sqlite3_finalize(insert) }
                for id in stale { try step(insert, [.int(id)]) }
                try run("DELETE FROM dirs WHERE root=? AND id IN (SELECT id FROM stale)", [key])
                try run("DELETE FROM big_files WHERE root=? AND dir IN (SELECT id FROM stale)", [key])
                try run("DELETE FROM links WHERE root=? AND dir IN (SELECT id FROM stale)", [key])
            }
        } else {
            for table in ["dirs", "big_files", "links"] { try run("DELETE FROM \(table) WHERE root=?", [key]) }
        }

        let dir = try prepare("INSERT INTO dirs VALUES(?,?,?,?,?,?,?,?,?,?,?)")
        let big = try prepare("INSERT INTO big_files VALUES(?,?,?,?,?)")
        let link = try prepare("INSERT INTO links VALUES(?,?,?,?,?,?,?)")
        defer { [dir, big, link].forEach { sqlite3_finalize($0) } }
        // 読み込む時に親が先に来るように、親より大きい番号を付ける
        func insert(_ node: DirNode, parent: Int64) throws {
            let fresh = !partial || node.rowID == 0
            if fresh {
                next += 1
                node.rowID = next
            }
            if fresh || node.dirty {
                let id = node.rowID
                try step(dir, [key, .int(id), .int(parent), .text(node.name), .int(node.ownSize),
                               .int(Int64(node.ownFiles)), .int(node.ownRecent), .int(node.ownModified),
                               .int(node.unreadable ? 1 : 0),
                               .blob(node.inodes.withUnsafeBytes { Data($0) }),
                               .blob(node.created.flatMap { [Int64($0.day), $0.bytes] }.withUnsafeBytes { Data($0) })])
                for file in node.bigFiles {
                    try step(big, [key, .int(id), .text(file.name), .int(file.size), .int(file.modified)])
                }
                for file in node.links {
                    try step(link, [key, .int(id), .text(file.name), .int(Int64(bitPattern: file.inode)),
                                    .int(file.size), .int(file.modified), .int(file.recent ? 1 : 0)])
                }
                node.dirty = false
            }
            for child in node.children { try insert(child, parent: node.rowID) }
        }
        try insert(tree, parent: 0)
    }

    /// 大きいフォルダとファイルのうち、大きさが変わったものだけを履歴に残す
    private func writeHistory(_ tree: DirNode, snapshot id: Int64, previous: [String: Int64]) throws {
        let history = try prepare("INSERT OR REPLACE INTO dir_history VALUES(?,?,?)")
        defer { sqlite3_finalize(history) }
        var seen = Set<String>(), failure: Error?
        func record(_ path: String, _ size: Int64) {
            seen.insert(path)
            if let old = previous[path], abs(size - old) < historyDelta { return }
            do { try step(history, [.int(id), .text(path), .int(size)]) } catch { failure = error }
        }
        tree.walkPaths { node, path in
            // 親は中身より小さくならないので、小さいフォルダの中は見なくてよい
            guard failure == nil, node.size >= historyMinimum else { return false }
            record(path, node.size)
            let base = path.hasSuffix("/") ? path : path + "/"
            for file in node.bigFiles { record(base + file.name, file.size) }
            return true
        }
        // 消えた、または小さくなったフォルダは 0 として記録する
        for (path, size) in previous where size > 0 && !seen.contains(path) && failure == nil {
            do { try step(history, [.int(id), .text(path), .int(0)]) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    /// 指定した記録の時点での、フォルダごとの合計(snapshot が nil なら最新)
    public func sizes(root: String, at snapshot: Int64?) throws -> [String: Int64] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: Int64] = [:]
        try query("""
            SELECT h.path, h.size, MAX(h.snapshot) FROM dir_history h JOIN snapshots s ON s.id=h.snapshot
            WHERE s.root=? AND s.id<=? GROUP BY h.path
            """, [.text(root), .int(snapshot ?? Int64.max)]) { s in
            result[text(s, 0)] = sqlite3_column_int64(s, 1)
        }
        return result
    }

    /// 指定したパスの、記録された大きさの移り変わり。古い順
    public func histories(root: String, paths: Set<String>) throws -> [String: [(time: Date, size: Int64)]] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: [(time: Date, size: Int64)]] = [:]
        try query("""
            SELECT h.path, s.time, h.size FROM snapshots s JOIN dir_history h ON h.snapshot=s.id
            WHERE s.root=? ORDER BY s.id
            """, [.text(root)]) { s in
            let path = text(s, 0)
            guard paths.contains(path) else { return }
            result[path, default: []].append((Date(timeIntervalSince1970: sqlite3_column_double(s, 1)),
                                              sqlite3_column_int64(s, 2)))
        }
        return result
    }

    // MARK: - 使用量

    /// 起動ディスクの使用量だけを記録する。走査はしないので一瞬で終わる。
    /// 7日より前は1日1件に減らす
    public func recordUsage(_ used: Int64, time: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("INSERT INTO usage VALUES(?,?)", [.real(time.timeIntervalSince1970), .int(used)])
        try run("""
            DELETE FROM usage WHERE time<? AND rowid NOT IN
              (SELECT rowid FROM (SELECT rowid, MAX(time) FROM usage GROUP BY CAST(time/86400 AS INTEGER)))
            """, [.real(time.timeIntervalSince1970 - 7 * 86_400)])
    }

    public func usage() throws -> [(time: Date, used: Int64)] {
        lock.lock()
        defer { lock.unlock() }
        var result: [(time: Date, used: Int64)] = []
        try query("SELECT time,used FROM usage ORDER BY time") { s in
            result.append((Date(timeIntervalSince1970: sqlite3_column_double(s, 0)), sqlite3_column_int64(s, 1)))
        }
        return result
    }

    public func recordRemoval(path: String, size: Int64, time: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("INSERT INTO removals VALUES(?,?,?)",
                [.real(time.timeIntervalSince1970), .text(path), .int(size)])
    }

    /// 削除を取り消した項目の、一番新しい記録を消す
    public func forgetRemoval(path: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("DELETE FROM removals WHERE rowid=(SELECT MAX(rowid) FROM removals WHERE path=?)", [.text(path)])
    }

    public func removals(since: Date) throws -> [(path: String, size: Int64)] {
        lock.lock()
        defer { lock.unlock() }
        var result: [(String, Int64)] = []
        try query("SELECT path,size FROM removals WHERE time>=?", [.real(since.timeIntervalSince1970)]) { s in
            result.append((text(s, 0), sqlite3_column_int64(s, 1)))
        }
        return result
    }

    /// 直近7日はすべて、90日までは1日1件、それより古いものは週1件を残す
    public func thin(root: String, now: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        let all = try snapshots(root: root)
        var kept = Set<String>()
        var drop: [Int64] = []
        // 新しい順に見て、各区間の最後の1件を残す
        for snapshot in all.reversed() {
            let age = now.timeIntervalSince(snapshot.time)
            if age <= 7 * 86_400 { continue }
            let unit: Double = age <= 90 * 86_400 ? 86_400 : 7 * 86_400
            let key = "\(unit):\(Int(snapshot.time.timeIntervalSince1970 / unit))"
            if !kept.insert(key).inserted { drop.append(snapshot.id) }
        }
        for id in drop.sorted() { try remove(snapshot: id, root: root) }
        try enforceLimit(keeping: root)
        // 書き込みログが本体より大きく残らないように切り詰める
        try exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    /// 使っているページの大きさ(消して空いた分は含めない)
    func usedBytes() throws -> Int64 {
        var values: [Int64] = []
        for pragma in ["page_count", "freelist_count", "page_size"] {
            try query("PRAGMA \(pragma)") { values.append(sqlite3_column_int64($0, 0)) }
        }
        return (values[0] - values[1]) * values[2]
    }

    /// 上限を超えたら、古い記録から消す。それでも超える場合は、今の対象以外の記録を丸ごと消す。
    /// 今の対象の最新の記録は残す
    private func enforceLimit(keeping root: String) throws {
        var removed = false
        while try usedBytes() > sizeLimit {
            var victim: (id: Int64, root: String)?
            try query("""
                SELECT id, root FROM snapshots s WHERE id < (SELECT MAX(id) FROM snapshots WHERE root=s.root)
                ORDER BY time LIMIT 1
                """) { victim = (sqlite3_column_int64($0, 0), text($0, 1)) }
            if let victim {
                try remove(snapshot: victim.id, root: victim.root)
            } else {
                var other: String?
                try query("SELECT root FROM snapshots WHERE root<>? ORDER BY time LIMIT 1", [.text(root)]) {
                    other = text($0, 0)
                }
                guard let other else { break }
                try run("DELETE FROM dir_history WHERE snapshot IN (SELECT id FROM snapshots WHERE root=?)",
                        [.text(other)])
                for table in ["snapshots", "dirs", "big_files", "links"] {
                    try run("DELETE FROM \(table) WHERE root=?", [.text(other)])
                }
            }
            removed = true
        }
        // 空いた分をファイルから返す
        if removed { try exec("VACUUM") }
    }

    private func remove(snapshot id: Int64, root: String) throws {
        // 後の記録が参照できるように、変化分は次の記録へ引き継ぐ
        var next: Int64?
        try query("SELECT MIN(id) FROM snapshots WHERE root=? AND id>?", [.text(root), .int(id)]) { s in
            if sqlite3_column_type(s, 0) != SQLITE_NULL { next = sqlite3_column_int64(s, 0) }
        }
        if let next {
            try run("UPDATE OR IGNORE dir_history SET snapshot=? WHERE snapshot=?", [.int(next), .int(id)])
        }
        try run("DELETE FROM dir_history WHERE snapshot=?", [.int(id)])
        try run("DELETE FROM snapshots WHERE id=?", [.int(id)])
    }
}
