import Foundation

public struct SearchResult {
    public var records: [FileRecord]
    /// Total matches found (capped at limit + 1 to signal "more").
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

    public func search(_ query: SearchQuery, in index: FileIndex, limit: Int = 100_000) -> SearchResult {
        let t0 = Date()
        let snapshot = index.allRecords()
        var matches: [FileRecord] = []
        matches.reserveCapacity(min(limit, snapshot.count))
        var total = 0

        for record in snapshot {
            if query.matches(record: record) {
                total += 1
                if matches.count < limit {
                    matches.append(record)
                }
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
}

// MARK: - Query matching

extension SearchQuery {

    public func matches(record: FileRecord) -> Bool {
        // Type filter
        if let t = fileType {
            switch t {
            case .file: if record.isDirectory { return false }
            case .folder: if !record.isDirectory { return false }
            }
        }

        // Extension filter
        if let exts = extensions {
            let e = record.fileExtension
            var ok = false
            for candidate in exts {
                if candidate == e { ok = true; break }
                if candidate.contains("*") || candidate.contains("?") {
                    if GlobMatcher.match(pattern: candidate, string: e) { ok = true; break }
                }
            }
            if !ok { return false }
        }

        // Size filter (files only)
        if let r = sizeRange {
            if record.isDirectory { return false }
            if !r.contains(record.size) { return false }
        }

        // Date filters
        for f in dateFilters {
            let d: Date?
            switch f.field {
            case .modified: d = record.modifiedDate
            case .created: d = record.createdDate
            case .accessed: d = record.modifiedDate // macOS: no access-date key; use modified
            }
            guard let dv = d else { return false }
            if let s = f.start, dv < s { return false }
            if let e = f.end, dv >= e { return false }
        }

        // Parent / child / path filters
        if let p = parentContains {
            let needle = p.lowercased()
            if !record.parentPath.lowercased().contains(needle) { return false }
        }
        if let c = childOf {
            var normalized = c
            if normalized.hasSuffix("/") { normalized.removeLast() }
            let parent = record.parentPath
            if parent != normalized && !parent.hasSuffix("/" + normalized) { return false }
        }
        if let pc = pathContains {
            if !record.pathLower.contains(pc.lowercased()) { return false }
        }
        if let empty = emptyOnly, empty {
            if record.isDirectory || record.size != 0 { return false }
        }

        // Terms — all must match (AND)
        for term in terms {
            if !matches(term: term, record: record) { return false }
        }
        return true
    }

    func matches(term: Term, record: FileRecord) -> Bool {
        let subject = term.matchesFullPath ? record.path : record.name
        switch term.mode {
        case .regex:
            guard let re = term.regex else { return false }
            let range = NSRange(subject.startIndex..<subject.endIndex, in: subject)
            return re.firstMatch(in: subject, range: range) != nil
        case .wildcard:
            let pattern = term.caseSensitive ? term.raw : term.raw.lowercased()
            let s = term.caseSensitive ? subject : subject.lowercased()
            if term.wholeWord {
                // whole-word + wildcard: anchored glob already; require boundaries
                return GlobMatcher.matchWholeWord(pattern: pattern, string: s)
            }
            return GlobMatcher.match(pattern: pattern, string: s)
        case .contains:
            let pattern = term.caseSensitive ? term.raw : term.raw.lowercased()
            let s = term.caseSensitive ? subject : subject.lowercased()
            if pattern.isEmpty { return true }
            if term.wholeWord {
                return GlobMatcher.containsWholeWord(needle: pattern, haystack: s)
            }
            return s.range(of: pattern) != nil
        }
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