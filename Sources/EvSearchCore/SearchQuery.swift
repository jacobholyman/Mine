import Foundation

/// Parses Everything-style search syntax into an expression tree.
///
/// Mirrors the search syntax documented in everything.exe 1.4.1.1032's
/// built-in help (analysis/extracted/strings_ascii.txt, "Search Syntax"):
///
/// Operators
/// - `space` AND, `|` OR, `!` NOT, `< >` grouping, `" "` exact phrase.
/// - OR binds tighter than AND (Everything's default "OR > AND"):
///   `a b|c` means `a AND (b OR c)`.
///
/// Modifiers (`mod:text` applies to that text; a bare `mod:` applies to
/// every following term; a `no` prefix disables): case:, ww:/wholeword:,
/// wfn:/wholefilename:/exact:, path:, regex:, wildcards:, diacritics:,
/// startwith:, endwith:, file:, folder:, ascii:/utf8: (accepted).
///
/// Macros: quot: apos: amp: lt: gt: #<n>: #x<n>:, and the type macros
/// audio: zip: doc: exe: pic: video: (extension lists copied verbatim
/// from the binary).
///
/// Functions: ext: size: dm:/dc:/da: (and long names) parent:/infolder:
/// child: childcount: childfilecount: childfoldercount: empty: depth:/
/// parents: root: len: count: filelist: type: shell: content: (and the
/// encoding variants), dupe: namepartdupe: sizedupe: dmdupe: dcdupe: dadupe:
///
/// Everything functions that need data Mine does not index (file
/// attributes, run history, media/image metadata, NTFS ids) raise a
/// QueryError instead of being matched as literal text.
public struct SearchQuery {

    // MARK: - Public model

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
        public var wholeFilename = false
        public var startWith = false
        public var endWith = false
        public var ignoreDiacritics = false
        /// Precompiled regex (mode == .regex only)
        var regex: NSRegularExpression?
        /// ASCII-lower-cased needle, compared with FileRecord.nameLower/pathLower.
        var needleLower: String
        /// The needle has non-ASCII cased letters (e.g. "É"), so ASCII
        /// lower-casing is not enough: fall back to Foundation folding.
        var needsUnicodeFold: Bool

        public init(raw: String, mode: TermMatchMode, caseSensitive: Bool, wholeWord: Bool, matchesFullPath: Bool) {
            self.raw = raw
            self.mode = mode
            self.caseSensitive = caseSensitive
            self.wholeWord = wholeWord
            self.matchesFullPath = matchesFullPath
            self.regex = nil
            self.needleLower = FileRecord.asciiLowercase(raw)
            self.needsUnicodeFold = raw.lowercased() != self.needleLower
            if mode == .regex {
                self.regex = try? NSRegularExpression(pattern: raw, options: caseSensitive ? [] : [.caseInsensitive])
            }
        }
    }

    public enum FileTypeFilter { case file, folder }

    public struct SizeRange {
        public var min: Int?   // inclusive lower bound
        public var max: Int?   // inclusive upper bound
        public init(min: Int?, max: Int?) { self.min = min; self.max = max }
        public func contains(_ size: Int) -> Bool {
            if let min = min, size < min { return false }
            if let max = max, size > max { return false }
            return true
        }
    }

    public struct DateFilter {
        public enum Field { case modified, created, accessed }
        public var field: Field
        public var start: Date?   // inclusive; nil = unbounded below
        public var end: Date?     // exclusive; nil = unbounded above
        /// `dm:unknown` — entries without that date.
        public var unknown = false
        public init(field: Field, start: Date?, end: Date?, unknown: Bool = false) {
            self.field = field; self.start = start; self.end = end; self.unknown = unknown
        }
    }

    /// Everything's duplicate-finding functions: keep only results whose
    /// chosen property is shared by at least one other result, grouped
    /// together (Everything: "sizedupe: Search for duplicated sizes").
    public enum DupeKey: Equatable {
        case name        // dupe:          same file name (case-insensitive)
        case namePart    // namepartdupe:  same name without extension
        case size        // sizedupe:      same size in bytes (files only)
        case modified    // dmdupe:        same date modified
        case created     // dcdupe:        same date created
        case accessed    // dadupe:        same date accessed (macOS: modified)
    }

    public enum ContentEncoding { case utf8, ansi, utf16LE, utf16BE }

    public enum Filter {
        case isFile, isFolder
        case ext(ExtensionSet)
        case size(SizeRange)             // files only
        case sizeUnknown                 // folders (Mine does not index folder sizes)
        case date(DateFilter)
        case inFolder(String)            // exact parent folder path (no subfolders)
        case parentName(String)          // parent folder's own name, lower-cased
        case under(String)               // folder path prefix, subfolders included (shell:)
        case child(Term)                 // folders holding a direct child matching Term
        case childCount(SizeRange)
        case childFileCount(SizeRange)
        case childFolderCount(SizeRange)
        case emptyFolder
        case depth(SizeRange)            // number of parent folders
        case root                        // top of an indexed tree
        case nameLength(SizeRange)
        case fileList(Set<String>)       // lower-cased names
        case type(String)                // lower-cased kind text
        case content(String, ContentEncoding, caseSensitive: Bool)
    }

    /// Extension list split into a hash set (exact) and glob patterns, so
    /// the 70-entry video: macro costs one lookup per record.
    public struct ExtensionSet {
        public var exact: Set<String>     // lower-cased, dot-less; "" = no extension
        public var globs: [String]
        public init(_ list: [String]) {
            exact = Set(list.filter { !$0.contains("*") && !$0.contains("?") })
            globs = list.filter { $0.contains("*") || $0.contains("?") }
        }
    }

    public indirect enum Node {
        case all
        case and([Node])
        case or([Node])
        case not(Node)
        case term(Term)
        case filter(Filter)
    }

    /// The parsed expression.
    public var root: Node = .all
    public var dupeKey: DupeKey?
    /// `count:<max>` — limit the number of results.
    public var maxCount: Int?

    // Flat summary of what was parsed (first occurrence of each) — kept for
    // callers and tests that inspect a simple query.
    public var terms: [Term] = []
    public var fileType: FileTypeFilter?
    public var extensions: [String]?
    public var sizeRange: SizeRange?
    public var dateFilters: [DateFilter] = []

    /// True when some filter needs the folder/child table (child:, empty:, ...).
    public internal(set) var needsFolderInfo = false

    public init() {}

    public var isEmpty: Bool {
        if case .all = root { return dupeKey == nil && maxCount == nil }
        return false
    }

    // MARK: - Parsing entry points

    public static func parse(_ text: String) throws -> SearchQuery {
        let parser = Parser(tokens: lex(text))
        try parser.run()
        return parser.query
    }

    /// Split on whitespace, honouring double quotes (used for highlighting).
    public static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var hasToken = false
        for ch in text {
            if ch == "\"" { inQuotes.toggle(); hasToken = true; continue }
            if (ch == " " || ch == "\t") && !inQuotes {
                if hasToken { tokens.append(current); current = ""; hasToken = false }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken { tokens.append(current) }
        return tokens
    }

    // MARK: - Lexer

    enum Token {
        case word(String, colon: Int?)   // colon: offset of the first unquoted ':'
        case or, not, open, close
    }

    static func lex(_ text: String) -> [Token] {
        var out: [Token] = []
        var cur: [Character] = []
        var has = false
        var inQuotes = false
        var colon: Int? = nil

        func flush() {
            if has { out.append(.word(String(cur), colon: colon)) }
            cur = []; has = false; colon = nil
        }
        // Right after `function:` a < > = belongs to the value (size:>1mb).
        func inComparisonPosition() -> Bool {
            guard let c = colon else { return false }
            return cur[(c + 1)...].allSatisfy { $0 == "<" || $0 == ">" || $0 == "=" }
        }
        // filelist:a.txt|b.txt keeps its pipes.
        func inFileList() -> Bool {
            guard let c = colon else { return false }
            return String(cur[..<c]).lowercased() == "filelist"
        }

        for ch in text {
            if ch == "\"" { inQuotes.toggle(); has = true; continue }
            if inQuotes { cur.append(ch); continue }
            if ch == " " || ch == "\t" || ch == "\n" { flush(); continue }
            switch ch {
            case "|":
                if inFileList() { cur.append(ch); continue }
                flush(); out.append(.or); continue
            case "!" where !has:
                out.append(.not); continue
            case "<":
                if inComparisonPosition() { cur.append(ch); continue }
                flush(); out.append(.open); continue
            case ">":
                if inComparisonPosition() { cur.append(ch); continue }
                flush(); out.append(.close); continue
            case ":" where colon == nil:
                colon = cur.count
            default:
                break
            }
            cur.append(ch)
            has = true
        }
        flush()
        return out
    }

    // MARK: - Modifiers

    struct Mods {
        var caseSensitive = false
        var wholeWord = false
        var wholeFilename = false
        var path = false
        var regex = false
        var wildcards: Bool? = nil      // nil = auto-detect * ?
        var ignoreDiacritics = false
        var startWith = false
        var endWith = false
    }

    enum ModEffect { case none, onlyFiles, onlyFolders }

    /// Applies a modifier keyword to `mods`. Returns nil when `key` is not a
    /// modifier.
    static func applyModifier(_ rawKey: String, to mods: inout Mods) -> ModEffect? {
        var key = rawKey
        // filtercase:, nofiltercase: ... are the filter-definition spellings.
        if key.hasPrefix("nofilter") { key = "no" + key.dropFirst("nofilter".count) }
        else if key.hasPrefix("filter") { key = String(key.dropFirst("filter".count)) }
        switch key {
        case "case": mods.caseSensitive = true
        case "nocase": mods.caseSensitive = false
        case "ww", "wholeword", "wholewords": mods.wholeWord = true
        case "noww", "nowholeword", "nowholewords": mods.wholeWord = false
        case "wfn", "wholefilename", "exact": mods.wholeFilename = true
        case "nowfn", "nowholefilename", "noexact": mods.wholeFilename = false
        case "path": mods.path = true
        case "nopath": mods.path = false
        case "regex": mods.regex = true
        case "noregex": mods.regex = false
        case "wildcards": mods.wildcards = true
        case "nowildcards": mods.wildcards = false
        case "diacritics": mods.ignoreDiacritics = false
        case "nodiacritics": mods.ignoreDiacritics = true
        case "startwith": mods.startWith = true
        case "endwith": mods.endWith = true
        // Fast-ASCII vs full UTF-8 case comparison is a speed switch in
        // Everything; Mine's comparison does not depend on it.
        case "ascii", "noascii", "utf8": break
        case "file", "files", "nofolders": return .onlyFiles
        case "folder", "folders", "nofiles": return .onlyFolders
        case "nofileonly", "nofolderonly": break
        default: return nil
        }
        return ModEffect.none
    }

    // MARK: - Macros (extension lists verbatim from everything.exe)

    static let typeMacros: [String: [String]] = [
        "audio": "aac;ac3;aif;aifc;aiff;au;cda;dts;fla;flac;it;m1a;m2a;m3u;m4a;m4b;m4p;mid;midi;mka;mod;mp2;mp3;mpa;ogg;ra;rmi;snd;spc;umx;voc;wav;wma;xm",
        "zip": "7z;ace;arj;bz2;cab;gz;gzip;jar;r00;r01;r02;r03;r04;r05;r06;r07;r08;r09;r10;r11;r12;r13;r14;r15;r16;r17;r18;r19;r20;r21;r22;r23;r24;r25;r26;r27;r28;r29;rar;tar;tgz;z;zip",
        "doc": "c;chm;cpp;csv;cxx;doc;docm;docx;dot;dotm;dotx;h;hpp;htm;html;hxx;ini;java;lua;mht;mhtml;odt;pdf;potx;potm;ppam;ppsm;ppsx;pps;ppt;pptm;pptx;rtf;sldm;sldx;thmx;txt;vsd;wpd;wps;wri;xlam;xls;xlsb;xlsm;xlsx;xltm;xltx;xml",
        "exe": "bat;cmd;exe;msi;msp;scr",
        "pic": "ani;bmp;gif;ico;jpe;jpeg;jpg;pcx;png;psd;tga;tif;tiff;webp;wmf",
        "video": "3g2;3gp;3gp2;3gpp;amr;amv;asf;avi;bdmv;bik;d2v;divx;drc;dsa;dsm;dss;dsv;evo;f4v;flc;fli;flic;flv;hdmov;ifo;ivf;m1v;m2p;m2t;m2ts;m2v;m4v;mkv;mp2v;mp4;mp4v;mpe;mpeg;mpg;mpls;mpv2;mpv4;mov;mts;ogm;ogv;pss;pva;qt;ram;ratdvd;rm;rmm;rmvb;roq;rpm;smil;smk;swf;tp;tpr;ts;vob;vp6;webm;wm;wmp;wmv",
    ].mapValues { $0.split(separator: ";").map(String.init) }

    static let literalMacros: [String: String] = [
        "quot": "\"", "apos": "'", "amp": "&", "lt": "<", "gt": ">",
    ]

    /// `#38:` (decimal) / `#x26:` (hex) literal characters.
    static func numericCharMacro(_ key: String) -> String? {
        guard key.hasPrefix("#") else { return nil }
        let body = key.dropFirst()
        let value: UInt32?
        if body.hasPrefix("x") { value = UInt32(body.dropFirst(), radix: 16) } else { value = UInt32(body) }
        guard let v = value, let scalar = Unicode.Scalar(v) else { return nil }
        return String(Character(scalar))
    }

    /// Functions and keywords in everything.exe's help that need data Mine
    /// does not index, or that only make sense on Windows/NTFS.
    static let unsupportedEverythingFunctions: [String: String] = {
        var m: [String: String] = [:]
        for k in ["attrib", "attribute", "attributes", "attribdupe", "attributedupe", "attributesdupe", "dupeattrib"] {
            m[k] = "file attributes are not indexed"
        }
        for k in ["dr", "daterun", "rc", "recentchange", "runcount"] {
            m[k] = "run history / recent-change dates are not recorded"
        }
        for k in ["album", "artist", "comment", "genre", "title", "track", "year",
                  "bitdepth", "dimensions", "dimension", "width", "wide", "height", "high", "orientation"] {
            m[k] = "media / image metadata is not indexed"
        }
        for k in ["frn", "fsi", "filelistfilename"] {
            m[k] = "Windows/NTFS-only"
        }
        return m
    }()

    // MARK: - Shell folders (shell:<name>)

    static func shellFolder(_ name: String) -> String? {
        let home = NSHomeDirectory()
        switch name.lowercased() {
        case "desktop": return home + "/Desktop"
        case "documents", "personal", "mydocuments": return home + "/Documents"
        case "downloads": return home + "/Downloads"
        case "music", "mymusic": return home + "/Music"
        case "pictures", "mypictures": return home + "/Pictures"
        case "videos", "movies", "myvideo": return home + "/Movies"
        case "profile", "home": return home
        case "applications", "programfiles": return "/Applications"
        case "library", "appdata": return home + "/Library"
        default: return nil
        }
    }

    // MARK: - Number / size parsing

    /// Parses `n`, `=n`, `<n`, `<=n`, `>n`, `>=n`, `a..b`, `a-b`.
    static func parseRange(_ value: String, _ one: (String) -> Int?) throws -> SizeRange {
        let v = value.trimmingCharacters(in: .whitespaces)
        func req(_ s: String) throws -> Int {
            guard let n = one(s) else { throw QueryError("cannot parse number '\(s)'") }
            return n
        }
        if v.hasPrefix(">=") { return SizeRange(min: try req(String(v.dropFirst(2))), max: nil) }
        if v.hasPrefix("<=") { return SizeRange(min: nil, max: try req(String(v.dropFirst(2)))) }
        if v.hasPrefix(">") { return SizeRange(min: try req(String(v.dropFirst())) + 1, max: nil) }
        if v.hasPrefix("<") { return SizeRange(min: nil, max: max(0, try req(String(v.dropFirst())) - 1)) }
        if v.hasPrefix("=") { let n = try req(String(v.dropFirst())); return SizeRange(min: n, max: n) }
        for sep in ["..", "-"] {
            if let r = v.range(of: sep) {
                let a = String(v[..<r.lowerBound]), b = String(v[r.upperBound...])
                return SizeRange(min: a.isEmpty ? nil : try req(a), max: b.isEmpty ? nil : try req(b))
            }
        }
        let n = try req(v)
        return SizeRange(min: n, max: n)
    }

    static func parseCount(_ value: String) throws -> SizeRange {
        try parseRange(value) { Int($0) }
    }

    /// `1.5mb` → bytes. Units b, kb/k, mb/m, gb/g, tb/t (1024-based).
    static func parseBytes(_ s: String) -> Int? {
        var num = "", unit = ""
        for ch in s.lowercased() {
            if (ch.isNumber || ch == ".") && unit.isEmpty { num.append(ch) } else { unit.append(ch) }
        }
        guard let n = Double(num) else { return nil }
        let mult: Double
        switch unit {
        case "", "b": mult = 1
        case "kb", "k": mult = 1024
        case "mb", "m": mult = 1024 * 1024
        case "gb", "g": mult = 1024 * 1024 * 1024
        case "tb", "t": mult = 1024 * 1024 * 1024 * 1024
        default: return nil
        }
        return Int(n * mult)
    }

    public static func parseSizeRange(_ value: String) throws -> SizeRange {
        let kb = 1024, mb = 1024 * 1024
        // Size constants from everything.exe's help.
        switch value.lowercased() {
        case "empty": return SizeRange(min: 0, max: 0)
        case "tiny": return SizeRange(min: 1, max: 10 * kb)
        case "small": return SizeRange(min: 10 * kb + 1, max: 100 * kb)
        case "medium": return SizeRange(min: 100 * kb + 1, max: mb)
        case "large": return SizeRange(min: mb + 1, max: 16 * mb)
        case "huge": return SizeRange(min: 16 * mb + 1, max: 128 * mb)
        case "gigantic": return SizeRange(min: 128 * mb + 1, max: nil)
        default: return try parseRange(value, parseBytes)
        }
    }

    // MARK: - Date parsing

    /// Returns a [start, end) pair; nil = unbounded on that side.
    public static func parseDateRange(_ value: String, now: Date = Date()) throws -> (Date?, Date?) {
        let v = value.lowercased().trimmingCharacters(in: .whitespaces)
        func iv(_ s: String) throws -> DateInterval {
            guard let i = dateInterval(s, now: now) else { throw QueryError("cannot parse date value '\(value)'") }
            return i
        }
        if v.hasPrefix(">=") { return (try iv(String(v.dropFirst(2))).start, nil) }
        if v.hasPrefix("<=") { return (nil, try iv(String(v.dropFirst(2))).end) }
        if v.hasPrefix(">") { return (try iv(String(v.dropFirst())).end, nil) }
        if v.hasPrefix("<") { return (nil, try iv(String(v.dropFirst())).start) }
        if v.hasPrefix("=") { let i = try iv(String(v.dropFirst())); return (i.start, i.end) }
        if let r = v.range(of: "..") {
            let a = String(v[..<r.lowerBound]), b = String(v[r.upperBound...])
            return (a.isEmpty ? nil : try iv(a).start, b.isEmpty ? nil : try iv(b).end)
        }
        if let i = dateInterval(v, now: now) { return (i.start, i.end) }
        // a-b range: try every '-' as the separator (ISO dates contain '-').
        var idx = v.startIndex
        while let r = v.range(of: "-", range: idx..<v.endIndex) {
            let a = String(v[..<r.lowerBound]), b = String(v[r.upperBound...])
            if let ia = dateInterval(a, now: now), let ib = dateInterval(b, now: now) {
                return (ia.start, ib.end)
            }
            idx = r.upperBound
        }
        throw QueryError("cannot parse date value '\(value)'")
    }

    static let monthNames = ["january", "february", "march", "april", "may", "june", "july",
                             "august", "september", "october", "november", "december"]
    static let weekdayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// A single date expression → the span of time it names.
    static func dateInterval(_ s: String, now: Date) -> DateInterval? {
        let cal = Calendar.current
        func day(_ d: Date) -> DateInterval { cal.dateInterval(of: .day, for: d)! }
        func span(_ a: Date, _ b: Date) -> DateInterval { DateInterval(start: min(a, b), end: max(a, b)) }

        switch s {
        case "today": return day(now)
        case "yesterday": return day(cal.date(byAdding: .day, value: -1, to: now)!)
        case "tomorrow": return day(cal.date(byAdding: .day, value: 1, to: now)!)
        default: break
        }
        // Month names (this year) and weekday names (most recent one).
        for (i, name) in monthNames.enumerated() where s == name || s == String(name.prefix(3)) {
            var c = cal.dateComponents([.year], from: now); c.month = i + 1; c.day = 1
            return cal.dateInterval(of: .month, for: cal.date(from: c)!)
        }
        for (i, name) in weekdayNames.enumerated() where s == name || s == String(name.prefix(3)) {
            let today = cal.component(.weekday, from: now) - 1
            let back = (today - i + 7) % 7
            return day(cal.date(byAdding: .day, value: -back, to: now)!)
        }

        // <last|past|prev|current|this|coming|next>[n]<unit>
        for prefix in ["last", "past", "previous", "prev", "current", "this", "coming", "next"] where s.hasPrefix(prefix) {
            let body = s.dropFirst(prefix.count)
            let digits = body.prefix { $0.isNumber }
            let unitText = String(body.dropFirst(digits.count))
            let n = Int(digits) ?? 1
            let unit: Calendar.Component
            switch unitText {
            case "year", "years", "y": unit = .year
            case "month", "months", "mo": unit = .month
            case "week", "weeks", "w": unit = .weekOfYear
            case "day", "days", "d": unit = .day
            case "hour", "hours", "h": unit = .hour
            case "minute", "minutes", "min", "mins": unit = .minute
            case "second", "seconds", "sec", "secs", "s": unit = .second
            case "" where !digits.isEmpty: unit = .day      // last7 = last 7 days
            default: return nil
            }
            switch prefix {
            case "current", "this":
                return cal.dateInterval(of: unit, for: now)
            case "prev", "previous":
                guard let cur = cal.dateInterval(of: unit, for: now) else { return nil }
                return span(cal.date(byAdding: unit, value: -n, to: cur.start)!, cur.start)
            case "coming", "next":
                return span(now, cal.date(byAdding: unit, value: n, to: now)!)
            default: // last / past: the trailing period up to now
                return span(cal.date(byAdding: unit, value: -n, to: now)!, Date.distantFuture)
            }
        }

        // Numeric dates: YYYY, YYYY-MM, YYYY-MM-DD, YYYYMM, YYYYMMDD, with
        // '-' or '/' separators and an optional Thh[:mm[:ss]] time.
        var datePart = s, timePart = ""
        if let t = s.firstIndex(of: "t") {
            datePart = String(s[..<t]); timePart = String(s[s.index(after: t)...])
        }
        var fields: [Int]
        if datePart.contains("-") || datePart.contains("/") {
            let parts = datePart.split(whereSeparator: { $0 == "-" || $0 == "/" })
            guard parts.count >= 1, parts.count <= 3, parts[0].count == 4 else { return nil }
            var f: [Int] = []
            for p in parts { guard let n = Int(p) else { return nil }; f.append(n) }
            fields = f
        } else {
            guard datePart.allSatisfy({ $0.isNumber }) else { return nil }
            switch datePart.count {
            case 4: fields = [Int(datePart)!]
            case 6: fields = [Int(datePart.prefix(4))!, Int(datePart.suffix(2))!]
            case 8: fields = [Int(datePart.prefix(4))!, Int(datePart.dropFirst(4).prefix(2))!, Int(datePart.suffix(2))!]
            default: return nil
            }
        }
        var times: [Int] = []
        if !timePart.isEmpty {
            guard fields.count == 3 else { return nil }
            let parts = timePart.contains(":")
                ? timePart.split(separator: ":").map(String.init)
                : stride(from: 0, to: timePart.count, by: 2).map {
                    String(Array(timePart)[$0..<min($0 + 2, timePart.count)])
                }
            for p in parts.prefix(3) { guard let n = Int(p.split(separator: ".")[0]) else { return nil }; times.append(n) }
        }
        var c = DateComponents()
        c.year = fields[0]
        c.month = fields.count > 1 ? fields[1] : 1
        c.day = fields.count > 2 ? fields[2] : 1
        c.hour = times.count > 0 ? times[0] : 0
        c.minute = times.count > 1 ? times[1] : 0
        c.second = times.count > 2 ? times[2] : 0
        guard (1...12).contains(c.month!), (1...31).contains(c.day!),
              let date = cal.date(from: c) else { return nil }
        let unit: Calendar.Component
        switch (fields.count, times.count) {
        case (1, _): unit = .year
        case (2, _): unit = .month
        case (_, 0): unit = .day
        case (_, 1): unit = .hour
        case (_, 2): unit = .minute
        default: unit = .second
        }
        return cal.dateInterval(of: unit, for: date)
    }

    // MARK: - Path helpers

    static func normalizeFolder(_ value: String) -> String {
        var p = (value as NSString).expandingTildeInPath
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

// MARK: - Parser

private final class Parser {
    let tokens: [SearchQuery.Token]
    var i = 0
    var sticky = SearchQuery.Mods()
    var query = SearchQuery()

    init(tokens: [SearchQuery.Token]) { self.tokens = tokens }

    func run() throws {
        var parts: [SearchQuery.Node] = []
        while i < tokens.count {
            parts.append(try parseAnd())
            if i < tokens.count { i += 1 } // stray '>'
        }
        query.root = Self.and(parts)
    }

    static func and(_ items: [SearchQuery.Node]) -> SearchQuery.Node {
        let flat = items.filter { if case .all = $0 { return false }; return true }
        if flat.isEmpty { return .all }
        if flat.count == 1 { return flat[0] }
        // Cheap tests first; content: last (it reads files).
        return .and(flat.enumerated().sorted {
            let (ca, cb) = (SearchQuery.cost($0.element), SearchQuery.cost($1.element))
            return ca != cb ? ca < cb : $0.offset < $1.offset
        }.map(\.element))
    }

    func parseAnd() throws -> SearchQuery.Node {
        var items: [SearchQuery.Node] = []
        while i < tokens.count {
            if case .close = tokens[i] { break }
            if case .or = tokens[i] { i += 1; continue }
            if let n = try parseOr() { items.append(n) }
        }
        return Self.and(items)
    }

    func parseOr() throws -> SearchQuery.Node? {
        var alts: [SearchQuery.Node] = []
        if let first = try parseUnary() { alts.append(first) }
        while i < tokens.count, case .or = tokens[i] {
            i += 1
            if let n = try parseUnary() { alts.append(n) }
        }
        if alts.isEmpty { return nil }
        return alts.count == 1 ? alts[0] : .or(alts)
    }

    func parseUnary() throws -> SearchQuery.Node? {
        guard i < tokens.count else { return nil }
        switch tokens[i] {
        case .not:
            i += 1
            guard let n = try parseUnary() else { return nil }
            return .not(n)
        case .open:
            i += 1
            let n = try parseAnd()
            if i < tokens.count, case .close = tokens[i] { i += 1 }
            return n
        case .close, .or:
            return nil
        case .word(let w, let colon):
            i += 1
            return try parseWord(w, colon: colon)
        }
    }

    // MARK: Words

    func parseWord(_ word: String, colon firstColon: Int?) throws -> SearchQuery.Node? {
        var mods = sticky
        var text = word
        var colon = firstColon
        var only: SearchQuery.FileTypeFilter? = nil

        while let c = colon {
            let chars = Array(text)
            let key = String(chars[..<c]).lowercased()
            let value = String(chars[(c + 1)...])

            if let effect = SearchQuery.applyModifier(key, to: &mods) {
                switch effect {
                case .onlyFiles: only = .file
                case .onlyFolders: only = .folder
                case .none: break
                }
                if value.isEmpty {
                    if let o = only {                       // bare file: / folder:
                        if query.fileType == nil { query.fileType = o }
                        return .filter(o == .file ? .isFile : .isFolder)
                    }
                    sticky = mods                           // bare case: etc. -> following terms
                    return nil
                }
                text = value
                colon = mods.regex ? nil : value.firstIndex(of: ":").map { value.distance(from: value.startIndex, to: $0) }
                continue
            }
            if let node = try function(key: key, value: value, mods: mods) {
                return wrap(node, only)
            }
            if handledGlobal(key: key, value: value) { return nil }
            if let lit = SearchQuery.literalMacros[key] ?? SearchQuery.numericCharMacro(key) {
                return wrap(.term(try makeTerm(lit + value, mods)), only)
            }
            if let reason = SearchQuery.unsupportedEverythingFunctions[key] {
                throw QueryError("'\(key):' is not supported by Mine (\(reason))")
            }
            break // unknown keyword: the whole text is a literal term
        }
        return wrap(.term(try makeTerm(text, mods)), only)
    }

    func wrap(_ node: SearchQuery.Node, _ only: SearchQuery.FileTypeFilter?) -> SearchQuery.Node {
        guard let o = only else { return node }
        return Self.and([.filter(o == .file ? .isFile : .isFolder), node])
    }

    func makeTerm(_ raw: String, _ mods: SearchQuery.Mods) throws -> SearchQuery.Term {
        let hasWild = raw.contains("*") || raw.contains("?")
        let mode: SearchQuery.TermMatchMode
        if mods.regex { mode = .regex }
        else if mods.wildcards == false { mode = .contains }
        else { mode = hasWild ? .wildcard : .contains }
        var t = SearchQuery.Term(raw: raw, mode: mode, caseSensitive: mods.caseSensitive,
                                 wholeWord: mods.wholeWord,
                                 // a term with '/' matches the full path (Everything's
                                 // match_path_when_search_contains_path_separator)
                                 matchesFullPath: mods.path || raw.contains("/"))
        t.wholeFilename = mods.wholeFilename
        t.startWith = mods.startWith
        t.endWith = mods.endWith
        t.ignoreDiacritics = mods.ignoreDiacritics
        if mode == .regex && t.regex == nil {
            throw QueryError("invalid regular expression '\(raw)'")
        }
        query.terms.append(t)
        return t
    }

    /// Keywords that change the whole result set (dupe family, count:).
    func handledGlobal(key: String, value: String) -> Bool {
        switch key {
        case "dupe": query.dupeKey = .name
        case "namepartdupe", "dupenamepart": query.dupeKey = .namePart
        case "sizedupe", "dupesize": query.dupeKey = .size
        case "dmdupe", "dupedm", "datemodifieddupe": query.dupeKey = .modified
        case "dcdupe", "dupedc", "datecreateddupe": query.dupeKey = .created
        case "dadupe", "dupeda", "dateaccesseddupe": query.dupeKey = .accessed
        default: return false
        }
        return true
    }

    func function(key: String, value: String, mods: SearchQuery.Mods) throws -> SearchQuery.Node? {
        typealias F = SearchQuery.Filter
        switch key {
        case "ext":
            let parts = value.split(whereSeparator: { $0 == ";" || $0 == "," }).map {
                String($0.drop(while: { $0 == "." })).lowercased()
            }
            let list = parts.isEmpty ? [""] : parts
            if query.extensions == nil { query.extensions = list }
            return .filter(.ext(SearchQuery.ExtensionSet(list)))

        case "audio", "zip", "doc", "exe", "pic", "video":
            let ext = SearchQuery.Node.filter(.ext(SearchQuery.ExtensionSet(SearchQuery.typeMacros[key]!)))
            return value.isEmpty ? ext : Self.and([ext, .term(try makeTerm(value, mods))])

        case "size":
            if value.lowercased() == "unknown" { return .filter(.sizeUnknown) }
            let r = try SearchQuery.parseSizeRange(value)
            if query.sizeRange == nil { query.sizeRange = r }
            return .filter(.size(r))

        case "dm", "datemodified", "dc", "datecreated", "da", "dateaccessed":
            let field: SearchQuery.DateFilter.Field
            switch key {
            case "dm", "datemodified": field = .modified
            case "dc", "datecreated": field = .created
            default: field = .accessed
            }
            let f: SearchQuery.DateFilter
            if value.lowercased() == "unknown" {
                f = SearchQuery.DateFilter(field: field, start: nil, end: nil, unknown: true)
            } else {
                let (s, e) = try SearchQuery.parseDateRange(value)
                f = SearchQuery.DateFilter(field: field, start: s, end: e)
            }
            query.dateFilters.append(f)
            return .filter(.date(f))

        case "parent", "infolder", "nosubfolders":
            guard !value.isEmpty else { throw QueryError("'\(key):' needs a folder") }
            if value.contains("/") || value.hasPrefix("~") {
                return .filter(.inFolder(SearchQuery.normalizeFolder(value)))
            }
            // Mine extension: a bare name matches the parent folder's name.
            return .filter(.parentName(FileRecord.asciiLowercase(value)))

        case "child":
            query.needsFolderInfo = true
            var t = try makeTerm(value, mods)
            t.matchesFullPath = false
            query.terms.removeLast() // not a term on the result itself
            return .filter(.child(t))

        case "childcount":
            query.needsFolderInfo = true
            return .filter(.childCount(try SearchQuery.parseCount(value)))
        case "childfilecount":
            query.needsFolderInfo = true
            return .filter(.childFileCount(try SearchQuery.parseCount(value)))
        case "childfoldercount":
            query.needsFolderInfo = true
            return .filter(.childFolderCount(try SearchQuery.parseCount(value)))

        case "empty":
            query.needsFolderInfo = true
            return .filter(.emptyFolder)

        case "depth", "parents":
            return .filter(.depth(try SearchQuery.parseCount(value)))

        case "root":
            query.needsFolderInfo = true
            return .filter(.root)

        case "len":
            return .filter(.nameLength(try SearchQuery.parseCount(value)))

        case "count":
            guard let n = Int(value), n >= 0 else { throw QueryError("'count:' needs a number") }
            query.maxCount = n
            return .all

        case "filelist":
            let names = value.split(separator: "|").map { FileRecord.asciiLowercase(String($0)) }
            return .filter(.fileList(Set(names)))

        case "type":
            guard !value.isEmpty else { throw QueryError("'type:' needs a type name") }
            return .filter(.type(value.lowercased()))

        case "shell":
            guard let p = SearchQuery.shellFolder(value) else {
                throw QueryError("unknown shell folder '\(value)' (try desktop, documents, downloads, music, pictures, videos, profile, applications, library)")
            }
            return .filter(.under(p))

        case "content", "utf8content":
            return .filter(.content(value, .utf8, caseSensitive: mods.caseSensitive))
        case "ansicontent", "contenta":
            return .filter(.content(value, .ansi, caseSensitive: mods.caseSensitive))
        case "utf16content", "utf16lecontent", "unicodecontent", "wcharcontent", "contentw":
            return .filter(.content(value, .utf16LE, caseSensitive: mods.caseSensitive))
        case "utf16becontent":
            return .filter(.content(value, .utf16BE, caseSensitive: mods.caseSensitive))

        default:
            return nil
        }
    }
}

extension SearchQuery {
    /// Relative evaluation cost, used to order AND operands.
    static func cost(_ n: Node) -> Int {
        switch n {
        case .all, .term: return 1
        case .filter(let f):
            switch f {
            case .content: return 100
            case .type: return 5
            case .child, .childCount, .childFileCount, .childFolderCount, .emptyFolder, .root: return 3
            default: return 1
            }
        case .not(let c): return cost(c)
        case .and(let cs), .or(let cs): return cs.map(cost).max() ?? 1
        }
    }
}

public struct QueryError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
