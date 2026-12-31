import Darwin
import Foundation

/// 今たくさん書き込んでいるプロセス。増加の原因を推定する参考にする
public struct Writer: Sendable, Identifiable {
    public var pid: Int32
    public var name: String
    public var bytes: Int64
    public var id: Int32 { pid }
}

public enum Writers {
    private static func written() -> [Int32: UInt64] {
        var pids = [Int32](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var result: [Int32: UInt64] = [:]
        for pid in pids.prefix(max(0, Int(count))) where pid > 0 {
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            if status == 0 { result[pid] = usage.ri_diskio_byteswritten }
        }
        return result
    }

    /// seconds の間の書き込み量が多い順。権限がないプロセスは含まれない
    public static func sample(seconds: Double = 3) async -> [Writer] {
        let before = written()
        try? await Task.sleep(for: .seconds(seconds))
        return written().compactMap { pid, total in
            guard let start = before[pid], total > start + 100_000 else { return nil }
            var buffer = [UInt8](repeating: 0, count: 256)
            let length = proc_name(pid, &buffer, UInt32(buffer.count))
            let name = String(decoding: buffer.prefix(Int(max(0, length))), as: UTF8.self)
            return Writer(pid: pid, name: name.isEmpty ? "pid \(pid)" : name, bytes: Int64(total - start))
        }.sorted { $0.bytes > $1.bytes }.prefix(8).map { $0 }
    }
}
