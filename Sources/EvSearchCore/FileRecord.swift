import Foundation

/// A single indexed file system entry — the macOS analogue of Everything's
/// in-memory database row (name, path, size, dates).
///
/// Everything keeps name/path/size/date-accessed/date-modified/date-created
/// per entry; we keep the subset that matters for search plus the two
/// lower-cased forms used for fast case-insensitive matching (the
/// `fast_ascii_search` analogue).
public struct FileRecord: Hashable, Sendable, Codable {
    /// Full path, e.g. `/Users/jacob/report.pdf`
    public var path: String
    /// Last path component, e.g. `report.pdf`
    public var name: String
    /// Parent directory path, e.g. `/Users/jacob`
    public var parentPath: String
    /// Size in bytes (0 for directories)
    public var size: Int
    public var isDirectory: Bool
    public var modifiedDate: Date?
    public var createdDate: Date?

    /// Pre-computed lower-cased forms for fast case-insensitive search.
    public internal(set) var nameLower: String = ""
    public internal(set) var pathLower: String = ""

    public init(path: String,
                name: String? = nil,
                parentPath: String? = nil,
                size: Int = 0,
                isDirectory: Bool = false,
                modifiedDate: Date? = nil,
                createdDate: Date? = nil) {
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.parentPath = parentPath ?? ((path as NSString).deletingLastPathComponent)
        self.size = size
        self.isDirectory = isDirectory
        self.modifiedDate = modifiedDate
        self.createdDate = createdDate
        self.nameLower = FileRecord.asciiLowercase(self.name)
        self.pathLower = FileRecord.asciiLowercase(path)
    }

    /// Fast ASCII-only lower-casing — the analogue of Everything's
    /// `fast_ascii_search`. Korean and most other scripts have no case,
    /// so only A–Z is mapped; strings without ASCII upper-case letters
    /// return themselves untouched (zero allocation).
    public static func asciiLowercase(_ s: String) -> String {
        // Fast reject: any ASCII upper-case letter present?
        var hasUpper = false
        for scal in s.unicodeScalars {
            if scal.value >= 65 && scal.value <= 90 { hasUpper = true; break }
        }
        if !hasUpper { return s }
        var out = String()
        out.reserveCapacity(s.count)
        for scal in s.unicodeScalars {
            let v = scal.value
            if v >= 65 && v <= 90 {
                out.unicodeScalars.append(UnicodeScalar(v + 32)!)
            } else {
                out.unicodeScalars.append(scal)
            }
        }
        return out
    }

    /// File extension without the dot, lower-cased (e.g. `pdf`).
    public var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    public var url: URL { URL(fileURLWithPath: path) }

    /// Human readable size, e.g. `1.2 MB`.
    public var sizeString: String {
        if isDirectory { return "<DIR>" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useAll]
        return formatter.string(fromByteCount: Int64(size))
    }
}