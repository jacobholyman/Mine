import Foundation

/// Parses Everything-style search syntax into a structured query.
///
/// Everything search rules mirrored here:
/// - Space-separated terms: every term must match (AND).
/// - A term matches the *file name* by default; a term containing `/`
///   matches the full path (Everything's path-separator behaviour).
/// - `*` / `?` in a term switch it to wildcard (glob) mode automatically.
/// - Quoted `"two words"` is one term.
/// - `keyword:value` tokens are search functions or flags:
///   file:, folder:, ext:, size:, dm:, dc:, da:, parent:, child:, path:,
///   empty:, regex:, case:, wholeword:, wildcards:
public struct SearchQuery {

    public enum TermMatchMode {
        case contains        // substring
        case wildcard        // glob (* ?) anchored to whole name
        case regex           // NSRegularExpression
    }

    public struct Term {
        public var raw: String
        public var mode: TermMatchMode
        public var caseSensitive: Bool
        public var wholeWord: Bool
        public var matchesFullPath: Bool
        /// Precompiled regex (mode == .regex only)
        var regex: NSRegularExpression?

        public init(raw: String, mode: TermMatchMode, caseSensitive: Bool, wholeWord: Bool, matchesFullPath: Bool) {
            self.raw = raw
            self.mode = mode
            self.caseSensitive = caseSensitive
            self.wholeWord = wholeWord
            self.matchesFullPath = matchesFullPath
            if mode == .regex {
                self.regex = try? NSRegularExpression(pattern: raw, options: caseSensitive ? [] : [.caseInsensitive])
            } else {
                self.regex = nil
            }
        }
    }

    public enum FileTypeFilter { case file, folder }

    public struct SizeRange {
        public var min: Int?   // inclusive lower bound in bytes
        public var max: Int?   // inclusive upper bound in bytes
        public func contains(_ size: Int) -> Bool {
            if let min = min, size < min { return false }
            if let max = max, size > max { return false }
            return true
        }
    }

    public struct DateFilter {
        public enum Field { case modified, created, accessed }
        public var field: Field
        public var start: Date?   // nil = unbounded below
        public var end: Date?     // nil = unbounded above
    }

    public var terms: [Term] = []
    public var fileType: FileTypeFilter?
    public var extensions: [String]?          // lower-cased, dot-less
    public var sizeRange: SizeRange?
    public var dateFilters: [DateFilter] = []
    public var parentContains: String?
    public var childOf: String?
    public var pathContains: String?
    public var emptyOnly: Bool?

    // Flag defaults (Everything: wildcards auto-detect, everything else off)
    private var regexMode = false
    private var caseSensitive = false
    private var wholeWord = false
    private var wildcardsOverride: Bool? = nil

    public init() {}

    public var isEmpty: Bool {
        terms.isEmpty && fileType == nil && extensions == nil && sizeRange == nil
            && dateFilters.isEmpty && parentContains == nil && childOf == nil
            && pathContains == nil && emptyOnly == nil
    }

    // MARK: - Parsing

    public static func parse(_ text: String) throws -> SearchQuery {
        var q = SearchQuery()
        let tokens = tokenize(text)
        for token in tokens {
            try q.apply(token: token)
        }
        return q
    }

    /// Split on whitespace, honouring double quotes.
    public static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var hasToken = false
        for ch in text {
            if ch == "\"" {
                inQuotes.toggle()
                hasToken = true
                continue
            }
            if ch == " " || ch == "\t" {
                if inQuotes {
                    // Preserve whitespace inside quotes
                    current.append(ch)
                    continue
                }
                if hasToken {
                    tokens.append(current)
                    current = ""
                    hasToken = false
                }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken { tokens.append(current) }
        return tokens
    }

    mutating func apply(token: String) throws {
        // keyword:value ?
        if let colon = token.firstIndex(of: ":") {
            let key = String(token[token.startIndex..<colon]).lowercased()
            let value = String(token[token.index(after: colon)...])
            if let handled = try applyKeyword(key: key, value: value) {
                if handled { return }
            }
        }
        // Plain search term
        appendTerm(raw: token)
    }

    /// Returns nil when the keyword is not recognised (token becomes a term),
    /// true when consumed.
    mutating func applyKeyword(key: String, value: String) throws -> Bool? {
        switch key {
        case "file":
            fileType = (value.lowercased() == "false") ? nil : .file
            return true
        case "folder":
            fileType = (value.lowercased() == "false") ? nil : .folder
            return true
        case "ext":
            let parts = value.split(separator: ",").map {
                $0.replacingOccurrences(of: ".", with: "").lowercased()
            }
            extensions = parts.isEmpty ? nil : parts
            return true
        case "size":
            sizeRange = try Self.parseSizeRange(value)
            return true
        case "dm", "dc", "da":
            let field: DateFilter.Field = key == "dm" ? .modified : (key == "dc" ? .created : .accessed)
            let range = try Self.parseDateRange(value)
            dateFilters.append(DateFilter(field: field, start: range.0, end: range.1))
            return true
        case "parent":
            parentContains = value
            return true
        case "child":
            childOf = value
            return true
        case "path":
            pathContains = value
            return true
        case "empty":
            emptyOnly = value.lowercased() != "false"
            return true
        case "regex":
            regexMode = value.lowercased() != "false"
            if regexMode { appendTerm(raw: value) }
            return true
        case "case":
            caseSensitive = value.lowercased() != "false"
            return true
        case "wholeword", "word":
            wholeWord = value.lowercased() != "false"
            return true
        case "wildcards":
            wildcardsOverride = value.lowercased() != "false"
            return true
        default:
            return nil // not a known keyword -> plain term
        }
    }

    mutating func appendTerm(raw: String) {
        let hasWildcardChars = raw.contains("*") || raw.contains("?")
        let mode: TermMatchMode
        if regexMode {
            mode = .regex
        } else if let override = wildcardsOverride {
            mode = override && hasWildcardChars ? .wildcard : .contains
        } else {
            mode = hasWildcardChars ? .wildcard : .contains
        }
        // A term containing a path separator matches the full path
        // (Everything's match_path_when_search_contains_path_separator).
        let matchesFullPath = raw.contains("/")
        terms.append(Term(raw: raw, mode: mode, caseSensitive: caseSensitive,
                          wholeWord: wholeWord, matchesFullPath: matchesFullPath))
    }

    // MARK: - Size parsing

    static func parseSizeRange(_ value: String) throws -> SizeRange {
        func bytes(_ n: Double, _ unit: String) -> Int {
            let mult: Double
            switch unit.lowercased() {
            case "kb", "k": mult = 1024
            case "mb", "m": mult = 1024 * 1024
            case "gb", "g": mult = 1024 * 1024 * 1024
            case "tb", "t": mult = 1024 * 1024 * 1024 * 1024
            default: mult = 1
            }
            return Int(n * mult)
        }
        func parseOne(_ s: String) -> Int {
            var num = ""
            var unit = ""
            for ch in s {
                if ch.isNumber || ch == "." { num.append(ch) } else { unit.append(ch) }
            }
            let n = Double(num) ?? 0
            return bytes(n, unit)
        }
        let v = value
        if v.hasPrefix(">=") { return SizeRange(min: parseOne(String(v.dropFirst(2))), max: nil) }
        if v.hasPrefix("<=") { return SizeRange(min: nil, max: parseOne(String(v.dropFirst(2)))) }
        if v.hasPrefix(">") { return SizeRange(min: parseOne(String(v.dropFirst(1))) + 1, max: nil) }
        if v.hasPrefix("<") { return SizeRange(min: nil, max: max(0, parseOne(String(v.dropFirst(1))) - 1)) }
        if v.contains("-") {
            let parts = v.split(separator: "-", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let lo = parts[0].isEmpty ? nil : parseOne(parts[0])
                let hi = parts[1].isEmpty ? nil : parseOne(parts[1])
                return SizeRange(min: lo, max: hi)
            }
        }
        // Bare value: exact size
        let exact = parseOne(v)
        return SizeRange(min: exact, max: exact)
    }

    // MARK: - Date parsing

    static func parseDateRange(_ value: String) throws -> (Date?, Date?) {
        let cal = Calendar.current
        let now = Date()
        let v = value.lowercased()
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        let df2 = DateFormatter()
        df2.locale = Locale(identifier: "en_US_POSIX")
        df2.timeZone = .current
        df2.dateFormat = "yyyy/MM/dd"

        func parseDate(_ s: String) -> Date? {
            df.date(from: s) ?? df2.date(from: s)
        }

        if v == "today" {
            return (cal.startOfDay(for: now), nil)
        }
        if v == "yesterday" {
            let y = cal.date(byAdding: .day, value: -1, to: now)!
            return (cal.startOfDay(for: y), cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: y))!)
        }
        if v == "thisweek" {
            return (cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now, nil)
        }
        if v.hasPrefix("last") || v.hasPrefix("past") {
            // last7 / last7d / last7days / pastmonth / pastyear ...
            let body = v.hasPrefix("last") ? String(v.dropFirst(4)) : String(v.dropFirst(4))
            var num = ""
            var unit = ""
            for ch in body {
                if ch.isNumber { num.append(ch) } else { unit.append(ch) }
            }
            let n = Int(num) ?? 1
            switch unit {
            case "year", "y": return (cal.date(byAdding: .year, value: -n, to: now), nil)
            case "month", "mo": return (cal.date(byAdding: .month, value: -n, to: now), nil)
            case "week", "w": return (cal.date(byAdding: .weekOfYear, value: -n, to: now), nil)
            default: return (cal.date(byAdding: .day, value: -n, to: now), nil)
            }
        }
        if v == "pastweek" { return (cal.date(byAdding: .day, value: -7, to: now), nil) }
        if v == "pastmonth" { return (cal.date(byAdding: .month, value: -1, to: now), nil) }
        if v == "pastyear" { return (cal.date(byAdding: .year, value: -1, to: now), nil) }

        if v.hasPrefix(">="), let d = parseDate(String(v.dropFirst(2))) { return (d, nil) }
        if v.hasPrefix("<="), let d = parseDate(String(v.dropFirst(2))) {
            return (nil, cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)))
        }
        if v.hasPrefix(">"), let d = parseDate(String(v.dropFirst(1))) {
            return (cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)), nil)
        }
        if v.hasPrefix("<"), let d = parseDate(String(v.dropFirst(1))) {
            return (nil, cal.startOfDay(for: d))
        }
        if v.contains("-") {
            let parts = v.split(separator: "-", maxSplits: 1).map(String.init)
            if parts.count == 2,
               let a = parseDate(parts[0]), let b = parseDate(parts[1]) {
                return (cal.startOfDay(for: a), cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: b)))
            }
        }
        if let d = parseDate(v) {
            return (cal.startOfDay(for: d), cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)))
        }
        throw QueryError("cannot parse date value '\(value)'")
    }
}

public struct QueryError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}