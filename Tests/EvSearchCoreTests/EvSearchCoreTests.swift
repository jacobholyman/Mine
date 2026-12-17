import XCTest
@testable import EvSearchCore

final class SearchQueryTests: XCTestCase {

    func testParseSimpleTerms() throws {
        let q = try SearchQuery.parse("report final")
        XCTAssertEqual(q.terms.count, 2)
        XCTAssertEqual(q.terms[0].raw, "report")
        XCTAssertEqual(q.terms[1].raw, "final")
        XCTAssertEqual(q.terms[0].mode, .contains)
    }

    func testQuotedPhrase() throws {
        let q = try SearchQuery.parse("\"quarterly report\"")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertEqual(q.terms[0].raw, "quarterly report")
    }

    func testWildcardAutoDetect() throws {
        let q = try SearchQuery.parse("*.pdf")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertEqual(q.terms[0].mode, .wildcard)
        let q2 = try SearchQuery.parse("plain")
        XCTAssertEqual(q2.terms[0].mode, .contains)
    }

    func testSearchFunctions() throws {
        let q = try SearchQuery.parse("file: ext:jpg,png size:>1mb dm:today")
        XCTAssertNil(q.terms.first) // all consumed as functions
        XCTAssertEqual(q.fileType, .file)
        XCTAssertEqual(q.extensions, ["jpg", "png"])
        XCTAssertEqual(q.sizeRange?.min, 1024 * 1024 + 1)
        XCTAssertEqual(q.dateFilters.count, 1)
        XCTAssertEqual(q.dateFilters[0].field, .modified)
    }

    func testRegexMode() throws {
        let q = try SearchQuery.parse("regex:^report.*\\.pdf$")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertEqual(q.terms[0].mode, .regex)
        XCTAssertNotNil(q.terms[0].regex)
    }

    func testCaseAndWholewordFlags() throws {
        let q = try SearchQuery.parse("case: wholeword: Report")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertTrue(q.terms[0].caseSensitive)
        XCTAssertTrue(q.terms[0].wholeWord)
    }

    func testPathTermMatchesFullPath() throws {
        let q = try SearchQuery.parse("etc/hosts")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertTrue(q.terms[0].matchesFullPath)
    }

    func testUnknownKeywordBecomesTerm() throws {
        let q = try SearchQuery.parse("foo:bar")
        XCTAssertEqual(q.terms.count, 1)
        XCTAssertEqual(q.terms[0].raw, "foo:bar")
    }

    func testSizeRangeParsing() throws {
        var r = try SearchQuery.parseSizeRange("100kb-1mb")
        XCTAssertEqual(r.min, 100 * 1024)
        XCTAssertEqual(r.max, 1024 * 1024)
        XCTAssertTrue(r.contains(500 * 1024))
        XCTAssertFalse(r.contains(2 * 1024 * 1024))

        r = try SearchQuery.parseSizeRange(">5gb")
        XCTAssertEqual(r.min, 5 * 1024 * 1024 * 1024 + 1)
        XCTAssertNil(r.max)

        r = try SearchQuery.parseSizeRange("0")
        XCTAssertEqual(r.min, 0)
        XCTAssertEqual(r.max, 0)
    }

    func testDateRangeParsing() throws {
        let cal = Calendar.current
        let (start, end) = try SearchQuery.parseDateRange("today")
        XCTAssertEqual(cal.startOfDay(for: Date()), start)
        XCTAssertEqual(cal.date(byAdding: .day, value: 1, to: start!), end) // the whole day

        let (s2, e2) = try SearchQuery.parseDateRange(">2024-06-01")
        XCTAssertNotNil(s2)
        XCTAssertNil(e2)

        let (s3, e3) = try SearchQuery.parseDateRange("last30")
        XCTAssertNotNil(s3)
        let days = cal.dateComponents([.day], from: s3!, to: Date()).day ?? 0
        XCTAssertEqual(days, 30, accuracy: 1)
    }
}

final class SearchEngineTests: XCTestCase {

    func makeIndex() -> FileIndex {
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/Users/jacob/Documents/report.pdf", size: 2048,
                       modifiedDate: Date()),
            FileRecord(path: "/Users/jacob/Documents/notes.txt", size: 100,
                       modifiedDate: Date()),
            FileRecord(path: "/Users/jacob/Downloads/report-final.pdf", size: 5 * 1024 * 1024,
                       modifiedDate: Date()),
            FileRecord(path: "/Users/jacob/Downloads", isDirectory: true),
            FileRecord(path: "/Users/jacob/empty.dat", size: 0, modifiedDate: Date()),
            FileRecord(path: "/Applications/Safari.app", isDirectory: true),
        ])
        return ix
    }

    func testSubstringMatch() throws {
        let q = try SearchQuery.parse("report")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
    }

    func testCaseInsensitiveByDefault() throws {
        let q = try SearchQuery.parse("REPORT")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
    }

    func testCaseSensitive() throws {
        let q = try SearchQuery.parse("case: REPORT")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 0)
    }

    func testWildcard() throws {
        let q = try SearchQuery.parse("report*.pdf")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
        let q2 = try SearchQuery.parse("*.txt")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 1)
        XCTAssertEqual(result2.records.first?.name, "notes.txt")
    }

    func testQuestionMarkWildcard() throws {
        let q = try SearchQuery.parse("note?.txt")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 1)
        let q2 = try SearchQuery.parse("note?.tx")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 0)
    }

    func testMultipleTermsAND() throws {
        let q = try SearchQuery.parse("report pdf")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
        let q2 = try SearchQuery.parse("report txt")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 0)
    }

    func testFileTypeFilter() throws {
        let q = try SearchQuery.parse("folder:")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2) // Downloads + Safari.app
        let q2 = try SearchQuery.parse("file: report")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 2)
    }

    func testExtensionFilter() throws {
        let q = try SearchQuery.parse("ext:pdf")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
        let q2 = try SearchQuery.parse("ext:pdf report")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 2)
    }

    func testSizeFilter() throws {
        let q = try SearchQuery.parse("size:>1mb")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 1)
        XCTAssertEqual(result.records.first?.name, "report-final.pdf")
    }

    func testEmptyFilter() throws {
        // Everything: "empty: Search for empty folders" — Downloads holds a file
        let result = SearchEngine().search(try SearchQuery.parse("empty:"), in: makeIndex())
        XCTAssertEqual(result.records.map(\.name), ["Safari.app"])
        // zero-byte files: size:0 / size:empty
        let zero = SearchEngine().search(try SearchQuery.parse("size:empty"), in: makeIndex())
        XCTAssertEqual(zero.records.map(\.name), ["empty.dat"])
    }

    func testRegex() throws {
        let q = try SearchQuery.parse("regex:^report.*pdf$")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 2)
        let q2 = try SearchQuery.parse("regex:^notes")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 1)
    }

    func testWholeWord() throws {
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/a/report.pdf"),
            FileRecord(path: "/a/unreported.pdf"),
        ])
        let q = try SearchQuery.parse("wholeword: report")
        let result = SearchEngine().search(q, in: ix)
        XCTAssertEqual(result.totalMatched, 1)
        XCTAssertEqual(result.records.first?.name, "report.pdf")
    }

    func testParentAndPathFilters() throws {
        let q = try SearchQuery.parse("parent:Downloads")
        let result = SearchEngine().search(q, in: makeIndex())
        // only report-final.pdf lives under /Users/jacob/Downloads
        XCTAssertEqual(result.totalMatched, 1)
        XCTAssertEqual(result.records.first?.name, "report-final.pdf")
        let q2 = try SearchQuery.parse("path:/Applications")
        let result2 = SearchEngine().search(q2, in: makeIndex())
        XCTAssertEqual(result2.totalMatched, 1)
    }

    func testResultLimit() throws {
        let q = try SearchQuery.parse("")
        let result = SearchEngine().search(q, in: makeIndex(), limit: 1)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.totalMatched, 6)
    }

    func testDirectoriesFirstOrdering() throws {
        // "s" matches: Downloads (dir), Safari.app (dir), notes.txt (file)
        let q = try SearchQuery.parse("s")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertGreaterThanOrEqual(result.records.count, 3)
        XCTAssertTrue(result.records[0].isDirectory, "directories must sort first")
        XCTAssertTrue(result.records[1].isDirectory)
    }

    func testGlobMatcher() {
        XCTAssertTrue(GlobMatcher.match(pattern: "*.pdf", string: "report.pdf"))
        XCTAssertTrue(GlobMatcher.match(pattern: "report*.pdf", string: "report-final.pdf"))
        XCTAssertFalse(GlobMatcher.match(pattern: "*.pdf", string: "report.txt"))
        XCTAssertTrue(GlobMatcher.match(pattern: "a*c", string: "abc"))
        XCTAssertTrue(GlobMatcher.match(pattern: "a*c", string: "ac"))
        XCTAssertFalse(GlobMatcher.match(pattern: "a*c", string: "ab"))
        XCTAssertTrue(GlobMatcher.match(pattern: "h?llo", string: "hello"))
        XCTAssertFalse(GlobMatcher.match(pattern: "h?llo", string: "hllo"))
        XCTAssertTrue(GlobMatcher.match(pattern: "*report*", string: "monthly report 2024.pdf"))
        // empty pattern matches everything
        XCTAssertTrue(GlobMatcher.match(pattern: "", string: "anything"))
    }

    func testWholeWordContainment() {
        XCTAssertTrue(GlobMatcher.containsWholeWord(needle: "report", haystack: "report.pdf"))
        XCTAssertTrue(GlobMatcher.containsWholeWord(needle: "report", haystack: "the report final"))
        XCTAssertFalse(GlobMatcher.containsWholeWord(needle: "report", haystack: "unreported"))
        XCTAssertFalse(GlobMatcher.containsWholeWord(needle: "report", haystack: "reports"))
        XCTAssertTrue(GlobMatcher.containsWholeWord(needle: "cat", haystack: "cat"))
    }

    // MARK: - Dupe functions (sizedupe:, dupe:, ...)

    func makeDupeIndex() -> FileIndex {
        let d1 = Date(timeIntervalSinceReferenceDate: 1_000)
        let d2 = Date(timeIntervalSinceReferenceDate: 2_000)
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/a/photo.jpg", size: 500, modifiedDate: d1),
            FileRecord(path: "/b/copy-of-photo.jpg", size: 500, modifiedDate: d2),
            FileRecord(path: "/c/Photo.JPG", size: 900, modifiedDate: d1),
            FileRecord(path: "/c/photo.png", size: 700, modifiedDate: d2),
            FileRecord(path: "/d/notes.txt", size: 500, modifiedDate: nil),
            FileRecord(path: "/d/unique.txt", size: 123, modifiedDate: nil),
            FileRecord(path: "/e", isDirectory: true),
            FileRecord(path: "/f", isDirectory: true),
        ])
        return ix
    }

    func testSizeDupe() throws {
        let r = SearchEngine().search(try SearchQuery.parse("sizedupe:"), in: makeDupeIndex())
        // three 500-byte files; folders (size 0) are excluded
        XCTAssertEqual(r.records.map(\.path), ["/a/photo.jpg", "/b/copy-of-photo.jpg", "/d/notes.txt"])
        XCTAssertEqual(r.totalMatched, 3)
    }

    func testSizeDupeCombinesWithFilters() throws {
        // only the jpgs are compared: 500, 500, 900 -> the two 500s
        let r = SearchEngine().search(try SearchQuery.parse("sizedupe: ext:jpg"), in: makeDupeIndex())
        XCTAssertEqual(r.totalMatched, 2)
        let none = SearchEngine().search(try SearchQuery.parse("sizedupe: ext:txt"), in: makeDupeIndex())
        XCTAssertEqual(none.totalMatched, 0)
    }

    func testNameDupeIsCaseInsensitive() throws {
        let r = SearchEngine().search(try SearchQuery.parse("dupe:"), in: makeDupeIndex())
        XCTAssertEqual(Set(r.records.map(\.path)), ["/a/photo.jpg", "/c/Photo.JPG"])
    }

    func testNamePartDupe() throws {
        let r = SearchEngine().search(try SearchQuery.parse("namepartdupe:"), in: makeDupeIndex())
        XCTAssertEqual(Set(r.records.map(\.path)), ["/a/photo.jpg", "/c/Photo.JPG", "/c/photo.png"])
    }

    func testDateModifiedDupeSkipsMissingDates() throws {
        let r = SearchEngine().search(try SearchQuery.parse("dmdupe:"), in: makeDupeIndex())
        XCTAssertEqual(r.totalMatched, 4) // d1 x2 + d2 x2; nil dates never match
    }

    func testDupeAliases() throws {
        XCTAssertEqual(try SearchQuery.parse("dupesize:").dupeKey, .size)
        XCTAssertEqual(try SearchQuery.parse("datecreateddupe:").dupeKey, .created)
        XCTAssertEqual(try SearchQuery.parse("dupenamepart:").dupeKey, .namePart)
        XCTAssertFalse(try SearchQuery.parse("sizedupe:").isEmpty)
    }

    func testUnsupportedEverythingFunctionThrows() {
        XCTAssertThrowsError(try SearchQuery.parse("attrib:H"))
        XCTAssertThrowsError(try SearchQuery.parse("album:x"))
        XCTAssertThrowsError(try SearchQuery.parse("regex:([")) // invalid regex is an error, not 0 results
    }

    func testExtSemicolonAndDateAliases() throws {
        let q = try SearchQuery.parse("ext:jpg;png datemodified:today")
        XCTAssertEqual(q.extensions ?? [], ["jpg", "png"])
        XCTAssertEqual(q.dateFilters.count, 1)
    }
}

final class FileIndexTests: XCTestCase {

    func testUpsertAndRemove() {
        let ix = FileIndex()
        ix.upsert(FileRecord(path: "/a/b.txt", size: 10))
        XCTAssertEqual(ix.count, 1)
        XCTAssertTrue(ix.contains(path: "/a/b.txt"))
        ix.upsert(FileRecord(path: "/a/b.txt", size: 20))
        XCTAssertEqual(ix.count, 1)
        XCTAssertEqual(ix.record(path: "/a/b.txt")?.size, 20)
        XCTAssertTrue(ix.remove(path: "/a/b.txt"))
        XCTAssertEqual(ix.count, 0)
        XCTAssertFalse(ix.remove(path: "/a/b.txt"))
    }

    func testRemoveTree() {
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/docs", isDirectory: true),
            FileRecord(path: "/docs/a.txt"),
            FileRecord(path: "/docs/sub/b.txt"),
            FileRecord(path: "/other/c.txt"),
        ])
        let removed = ix.removeTree(path: "/docs")
        XCTAssertEqual(removed, 3)
        XCTAssertEqual(ix.count, 1)
        XCTAssertNotNil(ix.record(path: "/other/c.txt"))
    }

    func testStats() {
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/d1", isDirectory: true),
            FileRecord(path: "/f1.txt"),
            FileRecord(path: "/f2.txt"),
        ])
        let s = ix.stats()
        XCTAssertEqual(s.files, 2)
        XCTAssertEqual(s.dirs, 1)
        XCTAssertEqual(s.total, 3)
    }

    func testConcurrentUpsert() {
        let ix = FileIndex()
        DispatchQueue.concurrentPerform(iterations: 8) { t in
            for i in 0..<500 {
                ix.upsert(FileRecord(path: "/t\(t)/f\(i).txt", size: i))
            }
        }
        XCTAssertEqual(ix.count, 4000)
    }
}

final class IndexStoreTests: XCTestCase {

    func testRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("evsearch-test-\(UUID().uuidString).dat")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let records = [
            FileRecord(path: "/Users/test/a.txt", size: 123,
                       modifiedDate: Date(timeIntervalSinceReferenceDate: 700_000_000),
                       createdDate: Date(timeIntervalSinceReferenceDate: 690_000_000)),
            FileRecord(path: "/Users/test/dir", isDirectory: true),
            FileRecord(path: "/Users/test/b.dat", size: 0, modifiedDate: nil, createdDate: nil),
        ]
        try IndexStore.save(records, to: tmp)
        let loaded = try IndexStore.load(from: tmp)
        XCTAssertEqual(loaded.count, 3)

        let a = loaded.first { $0.path == "/Users/test/a.txt" }
        XCTAssertEqual(a?.size, 123)
        XCTAssertEqual(a?.name, "a.txt")
        XCTAssertEqual(a?.parentPath, "/Users/test")
        XCTAssertNotNil(a?.modifiedDate)
        XCTAssertEqual(a?.modifiedDate?.timeIntervalSinceReferenceDate ?? 0, 700_000_000, accuracy: 0.001)

        let dir = loaded.first { $0.path == "/Users/test/dir" }
        XCTAssertTrue(dir?.isDirectory == true)

        let b = loaded.first { $0.path == "/Users/test/b.dat" }
        XCTAssertNil(b?.modifiedDate)
        XCTAssertNil(b?.createdDate)
        XCTAssertEqual(b?.size, 0)
    }

    func testLoadMissingFileThrows() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("evsearch-nope-\(UUID().uuidString).dat")
        XCTAssertThrowsError(try IndexStore.load(from: missing))
    }

    func testCorruptDataThrows() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("evsearch-bad-\(UUID().uuidString).dat")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data([1, 2, 3, 4, 5]).write(to: tmp)
        XCTAssertThrowsError(try IndexStore.load(from: tmp))
    }
}

/// Everything search syntax beyond single terms: operators, modifiers,
/// macros and functions (everything.exe 1.4.1.1032 "Search Syntax" help).
final class EverythingSyntaxTests: XCTestCase {

    let d = Date(timeIntervalSinceReferenceDate: 800_000_000) // 2026-05-09

    func index() -> FileIndex {
        let ix = FileIndex()
        ix.upsertAll([
            FileRecord(path: "/r", isDirectory: true),
            FileRecord(path: "/r/docs", isDirectory: true),
            FileRecord(path: "/r/docs/Report PSCAD.pdf", size: 2 * 1024 * 1024, modifiedDate: d),
            FileRecord(path: "/r/docs/pscad notes.txt", size: 5_000, modifiedDate: d),
            FileRecord(path: "/r/docs/unreported.doc", size: 50_000),
            FileRecord(path: "/r/pics", isDirectory: true),
            FileRecord(path: "/r/pics/cat.jpg", size: 300_000),
            FileRecord(path: "/r/pics/dog.png", size: 20 * 1024 * 1024),
            FileRecord(path: "/r/pics/old", isDirectory: true),
            FileRecord(path: "/r/music/song.mp3", size: 4_000_000),
            FileRecord(path: "/r/empty", isDirectory: true),
        ])
        return ix
    }

    func names(_ q: String) throws -> Set<String> {
        Set(SearchEngine().search(try SearchQuery.parse(q), in: index()).records.map(\.name))
    }

    // Operators

    func testOr() throws {
        XCTAssertEqual(try names("cat|dog"), ["cat.jpg", "dog.png"])
    }

    func testNot() throws {
        XCTAssertEqual(try names("pscad !ext:pdf"), ["pscad notes.txt"])
    }

    func testOrBindsTighterThanAnd() throws {
        // "a b|c" = a AND (b OR c)
        XCTAssertEqual(try names("pscad notes|report"), ["Report PSCAD.pdf", "pscad notes.txt"])
        XCTAssertEqual(try names("ext:jpg cat|dog"), ["cat.jpg"])
    }

    func testGrouping() throws {
        XCTAssertEqual(try names("<ext:jpg|ext:png> !cat"), ["dog.png"])
        // comparison signs right after a function colon are not brackets
        XCTAssertEqual(try names("<size:>10mb|ext:mp3>"), ["dog.png", "song.mp3"])
    }

    // Modifiers

    func testAttachedModifierKeepsItsText() throws {
        XCTAssertEqual(try names("case:PSCAD"), ["Report PSCAD.pdf"])
        XCTAssertEqual(try names("ww:report"), ["Report PSCAD.pdf"])
        XCTAssertEqual(try names("nocase:pscad"), ["Report PSCAD.pdf", "pscad notes.txt"])
    }

    func testStartEndWholeFilename() throws {
        XCTAssertEqual(try names("startwith:cat"), ["cat.jpg"])
        XCTAssertEqual(try names("endwith:.png"), ["dog.png"])
        XCTAssertEqual(try names("wfn:cat.jpg"), ["cat.jpg"])
        XCTAssertEqual(try names("wfn:cat"), [])
    }

    func testPathModifierAndFileFolder() throws {
        XCTAssertEqual(try names("path:pics file:"), ["cat.jpg", "dog.png"])
        XCTAssertEqual(try names("folder:o"), ["docs", "old"])
        XCTAssertEqual(try names("file:o ext:png|ext:doc"), ["dog.png", "unreported.doc"])
    }

    func testNoWildcards() throws {
        let ix = FileIndex()
        ix.upsertAll([FileRecord(path: "/x/a*b.txt"), FileRecord(path: "/x/axb.txt")])
        let r = SearchEngine().search(try SearchQuery.parse("nowildcards:a*b"), in: ix)
        XCTAssertEqual(r.records.map(\.name), ["a*b.txt"])
    }

    // Macros

    func testTypeMacros() throws {
        XCTAssertEqual(try names("pic:"), ["cat.jpg", "dog.png"])
        XCTAssertEqual(try names("audio:"), ["song.mp3"])
        XCTAssertEqual(try names("doc:"), ["Report PSCAD.pdf", "pscad notes.txt", "unreported.doc"])
        XCTAssertEqual(try names("pic:cat"), ["cat.jpg"])
    }

    func testLiteralMacros() throws {
        let ix = FileIndex()
        ix.upsertAll([FileRecord(path: "/x/R&D.txt"), FileRecord(path: "/x/RD.txt")])
        XCTAssertEqual(SearchEngine().search(try SearchQuery.parse("amp:"), in: ix).records.map(\.name), ["R&D.txt"])
        XCTAssertEqual(SearchEngine().search(try SearchQuery.parse("#38:"), in: ix).records.map(\.name), ["R&D.txt"])
    }

    // Functions

    func testSizeConstantsAndRanges() throws {
        XCTAssertEqual(try names("size:tiny"), ["pscad notes.txt"])
        XCTAssertEqual(try names("size:huge"), ["dog.png"])
        XCTAssertEqual(try names("size:1mb..5mb"), ["Report PSCAD.pdf", "song.mp3"])
    }

    func testDates() throws {
        XCTAssertEqual(try names("dm:2026-05-09"), ["Report PSCAD.pdf", "pscad notes.txt"])
        XCTAssertEqual(try names("dm:2026"), ["Report PSCAD.pdf", "pscad notes.txt"])
        XCTAssertEqual(try names("dm:202605"), ["Report PSCAD.pdf", "pscad notes.txt"])
        XCTAssertEqual(try names("dm:2025..2026"), ["Report PSCAD.pdf", "pscad notes.txt"])
        XCTAssertEqual(try names("dm:<2026"), [])
        XCTAssertEqual(try names("file: dm:unknown"),
                       ["unreported.doc", "cat.jpg", "dog.png", "song.mp3"])
        XCTAssertNoThrow(try SearchQuery.parse("dm:thisweek dc:prevmonth da:last2weeks dm:jan dm:monday"))
    }

    func testDateConstantsShape() throws {
        let cal = Calendar.current
        let now = Date()
        let (s, e) = try SearchQuery.parseDateRange("yesterday", now: now)
        XCTAssertEqual(s, cal.startOfDay(for: cal.date(byAdding: .day, value: -1, to: now)!))
        XCTAssertEqual(e, cal.startOfDay(for: now))
        let (ts, te) = try SearchQuery.parseDateRange("thismonth", now: now)
        XCTAssertEqual(ts, cal.dateInterval(of: .month, for: now)!.start)
        XCTAssertEqual(te, cal.dateInterval(of: .month, for: now)!.end)
    }

    func testParentChildFunctions() throws {
        XCTAssertEqual(try names("parent:/r/pics"), ["cat.jpg", "dog.png", "old"])
        XCTAssertEqual(try names("infolder:/r/pics/"), ["cat.jpg", "dog.png", "old"])
        XCTAssertEqual(try names("parent:pics"), ["cat.jpg", "dog.png", "old"])
        XCTAssertEqual(try names("child:cat.jpg"), ["pics"])
        XCTAssertEqual(try names("child:*.pdf"), ["docs"])
        XCTAssertEqual(try names("childcount:3"), ["r", "docs", "pics"]) // r: docs, pics, empty
        XCTAssertEqual(try names("childfoldercount:>=1"), ["r", "pics"])
        XCTAssertEqual(try names("empty:"), ["old", "empty"])
    }

    func testDepthRootLenCount() throws {
        XCTAssertEqual(try names("depth:1"), ["r"])
        // root: = top of an indexed tree (its parent folder is not indexed)
        XCTAssertEqual(try names("root:"), ["r", "song.mp3"])
        XCTAssertEqual(try names("len:7 file:"), ["cat.jpg", "dog.png"])
        let r = SearchEngine().search(try SearchQuery.parse("file: count:2"), in: index())
        XCTAssertEqual(r.records.count, 2)
    }

    func testFileList() throws {
        XCTAssertEqual(try names("filelist:cat.jpg|song.mp3"), ["cat.jpg", "song.mp3"])
    }

    func testType() throws {
        XCTAssertEqual(try names("type:folder"), ["r", "docs", "pics", "old", "empty"])
        let pdfKind = UTTypeKind.pdf
        XCTAssertEqual(try names("type:\"\(pdfKind)\""), ["Report PSCAD.pdf"])
    }

    func testContent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mine-content-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt")
        try "Hello Mine world".write(to: a, atomically: true, encoding: .utf8)
        try "nothing here".write(to: b, atomically: true, encoding: .utf8)
        let ix = FileIndex()
        ix.upsertAll([FileRecord(path: a.path, size: 16), FileRecord(path: b.path, size: 12)])
        func run(_ q: String) throws -> [String] {
            SearchEngine().search(try SearchQuery.parse(q), in: ix).records.map(\.name)
        }
        XCTAssertEqual(try run("content:mine"), ["a.txt"])
        XCTAssertEqual(try run("case:content:mine"), [])
        XCTAssertEqual(try run("content:\"mine world\""), ["a.txt"])
    }

    func testShell() throws {
        let ix = FileIndex()
        let home = NSHomeDirectory()
        ix.upsertAll([FileRecord(path: home + "/Downloads/x/a.zip"), FileRecord(path: home + "/Desktop/b.zip")])
        let r = SearchEngine().search(try SearchQuery.parse("shell:downloads"), in: ix)
        XCTAssertEqual(r.records.map(\.name), ["a.zip"])
        XCTAssertThrowsError(try SearchQuery.parse("shell:nowhere"))
    }
}

import UniformTypeIdentifiers
enum UTTypeKind {
    static var pdf: String { UTType.pdf.localizedDescription ?? "PDF" }
}
