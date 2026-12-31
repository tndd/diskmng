import Darwin
import Foundation

/// ディレクトリ直下の1項目
public struct Entry: Sendable {
    public var name: String
    public var isDirectory: Bool
    public var isSymlink: Bool
    public var inode: UInt64
    public var device: Int32
    public var linkCount: UInt32
    public var allocatedSize: Int64
    public var modified: Int64
    public var created: Int64
    public var flags: UInt32

    public var isDataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
}

public enum Listing {
    /// iCloud の未ダウンロードファイルを、走査が原因で取得しないようにする
    public static func disableMaterialization() {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                           IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    /// getattrlistbulk で直下の属性をまとめて取得する。読めない場合は nil。
    /// device を指定すると、別ボリュームのディレクトリは nil になる。
    public static func entries(at path: String, device: Int32? = nil) -> [Entry]? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        if let device {
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_dev == device else { return nil }
        }

        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_CRTIME) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FLAGS)
            | attrgroup_t(ATTR_CMN_FILEID)
        list.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let capacity = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        defer { buffer.deallocate() }

        var result: [Entry] = []
        while true {
            let count = getattrlistbulk(fd, &list, buffer, capacity, 0)
            if count == 0 { break }
            if count < 0 { return result.isEmpty ? nil : result }
            var record = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(record.loadUnaligned(as: UInt32.self))
                if let entry = parse(record) { result.append(entry) }
                record += length
            }
        }
        return result
    }

    private static func parse(_ record: UnsafeRawPointer) -> Entry? {
        var cursor = record + 4
        func read<T>(_ type: T.Type) -> T {
            let value = cursor.loadUnaligned(as: T.self)
            cursor += MemoryLayout<T>.size
            return value
        }
        let returned = read(attribute_set_t.self)
        func has(_ bit: Int32) -> Bool { returned.commonattr & attrgroup_t(bitPattern: bit) != 0 }
        if has(ATTR_CMN_ERROR), read(UInt32.self) != 0 { return nil }

        var entry = Entry(name: "", isDirectory: false, isSymlink: false, inode: 0, device: 0,
                          linkCount: 1, allocatedSize: 0, modified: 0, created: 0, flags: 0)
        if has(ATTR_CMN_NAME) {
            let start = cursor
            let ref = read(attrreference_t.self)
            let name = (start + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            entry.name = String(cString: name)
        }
        if has(ATTR_CMN_DEVID) { entry.device = read(Int32.self) }
        if has(ATTR_CMN_OBJTYPE) {
            let type = read(UInt32.self)
            entry.isDirectory = type == VDIR.rawValue
            entry.isSymlink = type == VLNK.rawValue
        }
        if has(ATTR_CMN_CRTIME) { entry.created = Int64(read(timespec.self).tv_sec) }
        if has(ATTR_CMN_MODTIME) { entry.modified = Int64(read(timespec.self).tv_sec) }
        if has(ATTR_CMN_FLAGS) { entry.flags = read(UInt32.self) }
        if has(ATTR_CMN_FILEID) { entry.inode = read(UInt64.self) }
        if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { entry.linkCount = read(UInt32.self) }
        if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 { entry.allocatedSize = read(Int64.self) }
        return entry.name.isEmpty ? nil : entry
    }
}
