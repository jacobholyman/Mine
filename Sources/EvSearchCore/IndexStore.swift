import Foundation

/// Binary persistence for the index — Everything's Everything.db analogue.
/// Saved on quit / periodically, loaded at startup for instant search
/// (Everything loads its DB at launch the same way).
public enum IndexStore {

    public static var defaultURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Mine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("index.dat")
    }

    private static let magic: [UInt8] = [0x45, 0x56, 0x49, 0x44] // "EVID"
    private static let version: UInt32 = 1

    // MARK: - Save

    public static func save(_ records: [FileRecord], to url: URL = defaultURL) throws {
        var data = Data()
        data.append(contentsOf: magic)
        appendUInt32(&data, version)
        appendUInt64(&data, UInt64(records.count))
        for r in records {
            appendString(&data, r.path)
            appendString(&data, r.name)
            appendString(&data, r.parentPath)
            appendInt64(&data, Int64(clamping: r.size))
            data.append(r.isDirectory ? 1 : 0)
            appendOptionalDate(&data, r.modifiedDate)
            appendOptionalDate(&data, r.createdDate)
        }
        // Atomic write: temp file + rename
        let tmp = url.appendingPathExtension("tmp")
        try data.write(to: tmp, options: .atomic)
        _ = try? FileManager.default.replaceItemAt(url, withItemAt: tmp)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.moveItem(at: tmp, to: url)
        }
    }

    // MARK: - Load

    public static func load(from url: URL = defaultURL) throws -> [FileRecord] {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        var offset = 0
        func need(_ n: Int) throws {
            guard offset + n <= data.count else { throw StoreError.truncated }
        }
        func readUInt32() throws -> UInt32 {
            try need(4)
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            offset += 4
            return v
        }
        func readUInt64() throws -> UInt64 {
            try need(8)
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
            offset += 8
            return v
        }
        func readInt64() throws -> Int64 {
            try need(8)
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int64.self) }
            offset += 8
            return v
        }
        func readString() throws -> String {
            let len = try Int(readUInt32())
            try need(len)
            let s = String(decoding: data[data.index(data.startIndex, offsetBy: offset)..<data.index(data.startIndex, offsetBy: offset + len)], as: UTF8.self)
            offset += len
            return s
        }
        func readByte() throws -> UInt8 {
            try need(1)
            let v = data[data.startIndex + offset]
            offset += 1
            return v
        }
        func readOptionalDate() throws -> Date? {
            let present = try readByte()
            if present == 0 { return nil }
            try need(8)
            let bits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
            offset += 8
            return Date(timeIntervalSinceReferenceDate: Double(bitPattern: UInt64(littleEndian: bits)))
        }

        guard data.count >= 8 else { throw StoreError.truncated }
        guard Array(data[data.startIndex..<data.startIndex + 4]) == magic else { throw StoreError.badMagic }
        offset = 4 // skip past magic
        let ver = try readUInt32()
        guard ver == version else { throw StoreError.unsupportedVersion(ver) }
        let count = try Int(readUInt64())
        var records: [FileRecord] = []
        records.reserveCapacity(min(count, 1_000_000))
        for _ in 0..<count {
            let path = try readString()
            let name = try readString()
            let parent = try readString()
            let size = Int(try readInt64())
            let isDir = try readByte() == 1
            let mod = try readOptionalDate()
            let created = try readOptionalDate()
            records.append(FileRecord(path: path, name: name, parentPath: parent,
                                      size: size, isDirectory: isDir,
                                      modifiedDate: mod, createdDate: created))
        }
        return records
    }

    public static func exists(at url: URL = defaultURL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public enum StoreError: Error, CustomStringConvertible {
        case truncated
        case badMagic
        case unsupportedVersion(UInt32)
        public var description: String {
            switch self {
            case .truncated: return "index store truncated"
            case .badMagic: return "not a Mine index store"
            case .unsupportedVersion(let v): return "unsupported index version \(v)"
            }
        }
    }

    // MARK: - Writers

    private static func appendUInt32(_ data: inout Data, _ v: UInt32) {
        withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
    }
    private static func appendUInt64(_ data: inout Data, _ v: UInt64) {
        withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
    }
    private static func appendInt64(_ data: inout Data, _ v: Int64) {
        withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
    }
    private static func appendString(_ data: inout Data, _ s: String) {
        let bytes = Array(s.utf8)
        appendUInt32(&data, UInt32(bytes.count))
        data.append(contentsOf: bytes)
    }
    private static func appendOptionalDate(_ data: inout Data, _ d: Date?) {
        if let d = d {
            data.append(1)
            let bits = d.timeIntervalSinceReferenceDate.bitPattern.littleEndian
            withUnsafeBytes(of: bits) { data.append(contentsOf: $0) }
        } else {
            data.append(0)
        }
    }
}