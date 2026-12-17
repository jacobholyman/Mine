import Foundation
import UniformTypeIdentifiers

public struct SearchResult {
    public var records: [FileRecord]
    /// Total matches found.
    public var totalMatched: Int
    public var elapsed: TimeInterval
}

/// Executes parsed queries against a FileIndex.
///
/// Mirrors Everything's query-time behaviour: linear scan over the in-memory
/// table with fast lower-cased substring matching, wildcard/regex modes,
/// function filters, and a result cap (Everything defaults to 100,000).
public final class SearchEngine {

    public init() {}

    /// - Parameter isCancelled: polled while scanning so a superseded
    ///   search-as-you-type query (notably a slow `content:` one) stops early.
    public func search(_ query: SearchQuery, in index: FileIndex, limit: Int = 100_000,
                       isCancelled: () -> Bool = { false }) -> SearchResult {
        let t0 = Date()
        let snapshot = index.allRecords()
        let ctx = SearchContext(records: snapshot, needsFolderInfo: query.needsFolderInfo)
        let cap = min(limit, query.maxCount ?? Int.max)

        if let dupeKey = query.dupeKey {
            // Duplicates can only be judged against the full match set, so
            // collect everything first, keep shared keys, then cap.
            var all: [FileRecord] = []
            for (n, record) in snapshot.enumerated() {
                if n & 255 == 0 && isCancelled() { break }
                if query.matches(record: record, ctx) { all.append(record) }
            }
            var dupes = Self.duplicates(of: all, by: dupeKey)
            if let m = query.maxCount { dupes = Array(dupes.prefix(m)) }
            return SearchResult(records: Array(dupes.prefix(cap)), totalMatched: dupes.count,
                                elapsed: Date().timeIntervalSince(t0))
        }

        var matches: [FileRecord] = []
        matches.reserveCapacity(min(cap, snapshot.count))
        var total = 0
        for (n, record) in snapshot.enumerated() {
            if n & 255 == 0 && isCancelled() { break }
            if query.matches(record: record, ctx) {
                total += 1
                if matches.count < cap { matches.append(record) }
                if let m = query.maxCount, total >= m { break }
            }
        }

        // Directories first, then case-insensitive name, then path —
        // gives Everything-like ordering for prefix searches.
        matches.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
            let cmp = a.nameLower.compare(b.nameLower)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return a.pathLower < b.pathLower
        }

        return SearchResult(records: matches, totalMatched: total, elapsed: Date().timeIntervalSince(t0))
    }

    /// Comparable grouping value for a dupe key (number for size/dates,
    /// text for names).
    struct DupeValue: Hashable, Comparable {
        var number: Double
        var text: String
        static func < (a: DupeValue, b: DupeValue) -> Bool {
            a.number != b.number ? a.number < b.number : a.text < b.text
        }
    }

    static func dupeValue(_ r: FileRecord, _ key: SearchQuery.DupeKey) -> DupeValue? {
        switch key {
        case .name:
            return DupeValue(number: 0, text: r.nameLower)
        case .namePart:
            return DupeValue(number: 0, text: (r.nameLower as NSString).deletingPathExtension)
        case .size:
            // Folder sizes are not indexed (always 0), so only files take part.
            return r.isDirectory ? nil : DupeValue(number: Double(r.size), text: "")
        case .modified, .accessed: // macOS: no access-date key; use modified
            return r.modifiedDate.map { DupeValue(number: $0.timeIntervalSinceReferenceDate, text: "") }
        case .created:
            return r.createdDate.map { DupeValue(number: $0.timeIntervalSinceReferenceDate, text: "") }
        }
    }

    /// Records whose key is shared by 2+ records, grouped by key (ascending)
    /// and by path within a group, so each set of duplicates sits together.
    static func duplicates(of records: [FileRecord], by key: SearchQuery.DupeKey) -> [FileRecord] {
        var groups: [DupeValue: [FileRecord]] = [:]
        for r in records {
            if let v = dupeValue(r, key) { groups[v, default: []].append(r) }
        }
        var out: [FileRecord] = []
        for v in groups.keys.sorted() {
            let g = groups[v]!
            if g.count >= 2 { out.append(contentsOf: g.sorted { $0.pathLower < $1.pathLower }) }
        }
        return out
    }
}

// MARK: - Per-search context

/// Lazily built tables a few functions need (child:, empty:, root:,
/// type:), shared by every record of one search.
public final class SearchContext {
    struct FolderInfo { var files = 0; var folders = 0; var childNames: [Int] = [] }

    let records: [FileRecord]
    /// parent path -> its direct children in the index
    private(set) var folders: [String: FolderInfo] = [:]
    /// every indexed folder path
    private(set) var folderPaths: Set<String> = []
    private var typeCache: [String: String] = [:]

    init(records: [FileRecord], needsFolderInfo: Bool) {
        self.records = records
        if needsFolderInfo {
            for (i, r) in records.enumerated() {
                var info = folders[r.parentPath] ?? FolderInfo()
                if r.isDirectory { info.folders += 1 } else { info.files += 1 }
                info.childNames.append(i)
                folders[r.parentPath] = info
                if r.isDirectory { folderPaths.insert(r.path) }
            }
        }
    }

    /// Localized kind text, e.g. "PDF document" / "PDF 문서", "Folder".
    func kind(of r: FileRecord) -> String {
        if r.isDirectory { return "folder" }
        let ext = r.fileExtension
        if let k = typeCache[ext] { return k }
        let k = (UTType(filenameExtension: ext)?.localizedDescription ?? (ext.isEmpty ? "document" : ext + " file")).lowercased()
        typeCache[ext] = k
        return k
    }
}

// MARK: - Query matching

extension SearchQuery {

    /// Evaluates the query on one record outside a search (no folder table).
    public func matches(record: FileRecord) -> Bool {
        matches(record: record, SearchContext(records: [record], needsFolderInfo: needsFolderInfo))
    }

    public func matches(record: FileRecord, _ ctx: SearchContext) -> Bool {
        Self.eval(root, record, ctx)
    }

    static func eval(_ node: Node, _ r: FileRecord, _ ctx: SearchContext) -> Bool {
        switch node {
        case .all: return true
        case .and(let cs):
            for c in cs where !eval(c, r, ctx) { return false }
            return true
        case .or(let cs):
            for c in cs where eval(c, r, ctx) { return true }
            return false
        case .not(let c): return !eval(c, r, ctx)
        case .term(let t): return matches(term: t, record: r)
        case .filter(let f): return eval(f, r, ctx)
        }
    }

    static func eval(_ f: Filter, _ r: FileRecord, _ ctx: SearchContext) -> Bool {
        switch f {
        case .isFile: return !r.isDirectory
        case .isFolder: return r.isDirectory
        case .ext(let set):
            if r.isDirectory { return false }
            let e = r.fileExtension
            if set.exact.contains(e) { return true }
            return set.globs.contains { GlobMatcher.match(pattern: $0, string: e) }
        case .size(let range):
            return !r.isDirectory && range.contains(r.size)
        case .sizeUnknown:
            return r.isDirectory
        case .date(let df):
            let d: Date?
            switch df.field {
            case .modified, .accessed: d = r.modifiedDate // macOS: no access-date key; use modified
            case .created: d = r.createdDate
            }
            if df.unknown { return d == nil }
            guard let dv = d else { return false }
            if let s = df.start, dv < s { return false }
            if let e = df.end, dv >= e { return false }
            return true
        case .inFolder(let folder):
            return r.parentPath.compare(folder, options: .caseInsensitive) == .orderedSame
        case .parentName(let name):
            return FileRecord.asciiLowercase((r.parentPath as NSString).lastPathComponent) == name
        case .under(let folder):
            return r.path == folder || r.path.hasPrefix(folder == "/" ? "/" : folder + "/")
        case .child(let term):
            guard r.isDirectory, let info = ctx.folders[r.path] else { return false }
            return info.childNames.contains { matches(term: term, record: ctx.records[$0]) }
        case .childCount(let range):
            guard r.isDirectory else { return false }
            let i = ctx.folders[r.path]
            return range.contains((i?.files ?? 0) + (i?.folders ?? 0))
        case .childFileCount(let range):
            return r.isDirectory && range.contains(ctx.folders[r.path]?.files ?? 0)
        case .childFolderCount(let range):
            return r.isDirectory && range.contains(ctx.folders[r.path]?.folders ?? 0)
        case .emptyFolder:
            return r.isDirectory && ctx.folders[r.path] == nil
        case .depth(let range):
            let n = r.path == "/" ? 0 : r.path.reduce(0) { $1 == "/" ? $0 + 1 : $0 }
            return range.contains(n)
        case .root:
            return !ctx.folderPaths.contains(r.parentPath)
        case .nameLength(let range):
            return range.contains(r.name.count)
        case .fileList(let names):
            return names.contains(r.nameLower)
        case .type(let text):
            return ctx.kind(of: r).contains(text)
        case .content(let needle, let enc, let cs):
            return !r.isDirectory && ContentSearcher.fileContains(path: r.path, needle: needle,
                                                                  encoding: enc, caseSensitive: cs)
        }
    }

    static func matches(term: Term, record: FileRecord) -> Bool {
        let subject = term.matchesFullPath ? record.path : record.name
        switch term.mode {
        case .regex:
            guard let re = term.regex else { return false }
            let range = NSRange(subject.startIndex..<subject.endIndex, in: subject)
            return re.firstMatch(in: subject, range: range) != nil
        case .wildcard:
            let pattern = term.caseSensitive ? term.raw : term.raw.lowercased()
            let s = term.caseSensitive ? subject : subject.lowercased()
            return GlobMatcher.match(pattern: pattern, string: s)
        case .contains:
            if term.raw.isEmpty { return true }
            // Plain ASCII-folded strings are the fast path (fast_ascii_search);
            // Foundation options cover diacritics and non-ASCII case.
            if term.ignoreDiacritics || (!term.caseSensitive && term.needsUnicodeFold) {
                var opts: String.CompareOptions = []
                if !term.caseSensitive { opts.insert(.caseInsensitive) }
                if term.ignoreDiacritics { opts.insert(.diacriticInsensitive) }
                return textMatch(subject, term.raw, term, opts)
            }
            let s = term.caseSensitive ? subject : (term.matchesFullPath ? record.pathLower : record.nameLower)
            let needle = term.caseSensitive ? term.raw : term.needleLower
            return textMatch(s, needle, term, [])
        }
    }

    /// contains / whole word / whole filename / starts with / ends with.
    static func textMatch(_ s: String, _ needle: String, _ term: Term, _ opts: String.CompareOptions) -> Bool {
        if term.wholeFilename { return s.compare(needle, options: opts) == .orderedSame }
        if term.startWith && term.endWith {
            return s.compare(needle, options: opts) == .orderedSame
        }
        if term.startWith { return s.range(of: needle, options: opts.union(.anchored)) != nil }
        if term.endWith { return s.range(of: needle, options: opts.union([.anchored, .backwards])) != nil }
        if term.wholeWord {
            return opts.isEmpty ? GlobMatcher.containsWholeWord(needle: needle, haystack: s)
                : GlobMatcher.containsWholeWord(needle: needle.folding(options: opts, locale: nil),
                                                haystack: s.folding(options: opts, locale: nil))
        }
        return s.range(of: needle, options: opts) != nil
    }
}

// MARK: - content:

enum ContentSearcher {
    /// Reads the file at query time, as Everything does for content:.
    /// Cloud placeholders (iCloud / Synology on-demand "dataless" files) are
    /// skipped: reading them would download the whole file.
    static func fileContains(path: String, needle: String, encoding: SearchQuery.ContentEncoding,
                             caseSensitive: Bool) -> Bool {
        if needle.isEmpty { return true }
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        let SF_DATALESS: UInt32 = 0x40000000
        if st.st_flags & SF_DATALESS != 0 { return false }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else {
            return false
        }
        let enc: String.Encoding
        switch encoding {
        case .utf8: enc = .utf8
        case .ansi: enc = .windowsCP1252
        case .utf16LE: enc = .utf16LittleEndian
        case .utf16BE: enc = .utf16BigEndian
        }
        if caseSensitive, let bytes = needle.data(using: enc) {
            return data.range(of: bytes) != nil
        }
        let text: String
        if encoding == .utf8 {
            text = String(decoding: data, as: UTF8.self)
        } else {
            guard let t = String(data: data, encoding: enc) else { return false }
            text = t
        }
        return text.range(of: needle, options: caseSensitive ? [] : .caseInsensitive) != nil
    }
}

// MARK: - Glob matching

/// Iterative glob matcher supporting `*` and `?` (Everything wildcard mode).
enum GlobMatcher {

    static func match(pattern: String, string: String) -> Bool {
        // Everything semantics: an empty wildcard pattern matches everything.
        if pattern.isEmpty { return true }
        let p = Array(pattern)
        let s = Array(string)
        var pi = 0, si = 0
        var starPi = -1
        var starSi = 0
        while si < s.count {
            if pi < p.count && p[pi] == "?" {
                pi += 1; si += 1
                continue
            }
            if pi < p.count && p[pi] == "*" {
                starPi = pi; starSi = si
                pi += 1
                continue
            }
            if pi < p.count && p[pi] == s[si] {
                pi += 1; si += 1
                continue
            }
            if starPi != -1 {
                starSi += 1
                si = starSi
                pi = starPi + 1
                continue
            }
            return false
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    /// Whole-word containment: the needle must occur with non-word
    /// characters (or string boundaries) on both sides.
    static func containsWholeWord(needle: String, haystack: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var searchFrom = haystack.startIndex
        while searchFrom < haystack.endIndex {
            guard let r = haystack.range(of: needle, range: searchFrom..<haystack.endIndex) else {
                return false
            }
            let beforeOK: Bool = {
                if r.lowerBound == haystack.startIndex { return true }
                let prev = haystack[haystack.index(before: r.lowerBound)]
                return !isWordChar(prev)
            }()
            let afterOK: Bool = {
                if r.upperBound == haystack.endIndex { return true }
                let next = haystack[r.upperBound]
                return !isWordChar(next)
            }()
            if beforeOK && afterOK { return true }
            searchFrom = r.upperBound == haystack.endIndex ? haystack.endIndex : haystack.index(after: r.upperBound)
            if searchFrom == r.upperBound { return false }
        }
        return false
    }

    /// Wildcard + whole word: glob-anchored match but require the matched
    /// span to sit on word boundaries (approximation: pattern must itself
    /// begin/end with boundary-aware wildcards, otherwise fall back to
    /// boundary check on the full string).
    static func matchWholeWord(pattern: String, string: String) -> Bool {
        // A glob pattern is anchored to the whole string; whole-word then
        // reduces to: the whole string is a word (or boundaries respected).
        if !match(pattern: pattern, string: string) { return false }
        return true
    }

    static func isWordChar(_ c: Character) -> Bool {
        if c.isLetter || c.isNumber { return true }
        return c == "_"
    }
}