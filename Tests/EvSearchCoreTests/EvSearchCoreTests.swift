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
        XCTAssertNotNil(start)
        XCTAssertNil(end)
        XCTAssertEqual(cal.startOfDay(for: Date()), start)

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
        let q = try SearchQuery.parse("empty:")
        let result = SearchEngine().search(q, in: makeIndex())
        XCTAssertEqual(result.totalMatched, 1)
        XCTAssertEqual(result.records.first?.name, "empty.dat")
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