import CoreServices
import Foundation

/// FSEvents に残っている変更履歴を読む
public enum Changes {
    public struct Change: Sendable {
        public var path: String
        public var recursive: Bool
    }

    public static func currentEventID() -> UInt64 { FSEventsGetCurrentEventId() }

    public static func volumeUUID(device: Int32) -> String? {
        guard let uuid = FSEventsCopyUUIDForDevice(device) else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private final class Collector: @unchecked Sendable {
        var changes: [Change] = []
        var invalid = false
        let done = DispatchSemaphore(value: 0)
    }

    /// since 以降に変化した root 配下のフォルダ。履歴が使えない場合は nil(全体を走査し直す)
    public static func since(_ eventID: UInt64, root: String, timeout: TimeInterval = 30) -> [Change]? {
        guard let volume = VolumeInfo(path: root) else { return nil }
        let collector = Collector()
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(collector).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let collector = Unmanaged<Collector>.fromOpaque(info!).takeUnretainedValue()
            let names = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
            for index in 0..<count {
                let flag = Int(flags[index])
                if flag & kFSEventStreamEventFlagHistoryDone != 0 {
                    collector.done.signal()
                    continue
                }
                if flag & (kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged) != 0 {
                    collector.invalid = true
                }
                collector.changes.append(Change(
                    path: names[index],
                    recursive: flag & kFSEventStreamEventFlagMustScanSubDirs != 0))
            }
        }

        let relative = volume.relativePath(of: root)
        guard let stream = FSEventStreamCreateRelativeToDevice(
            nil, callback, &context, volume.device, [relative] as CFArray, eventID, 0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        else { return nil }

        let queue = DispatchQueue(label: "diskmng.fsevents")
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        let finished = collector.done.wait(timeout: .now() + timeout) == .success
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)

        return queue.sync {
            guard finished, !collector.invalid else { return nil }
            // 相対パスを root 基準の絶対パスへ戻す
            return collector.changes.compactMap { change in
                var path = change.path
                while path.hasSuffix("/") { path.removeLast() }
                while path.hasPrefix("/") { path.removeFirst() }
                if path == relative { return Change(path: root, recursive: change.recursive) }
                let prefix = relative.isEmpty ? "" : relative + "/"
                guard path.hasPrefix(prefix) else { return nil }
                let base = root.hasSuffix("/") ? root : root + "/"
                return Change(path: base + path.dropFirst(prefix.count), recursive: change.recursive)
            }
        }
    }
}
