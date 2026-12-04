import Foundation
import EvSearchCore

// evsearch — command-line interface, the macOS analogue of Everything's
// IPC commands (-search, -index, ...).
//
// Usage:
//   evsearch index [paths...] [--exclude NAME]...   Build and save the index
//   evsearch search <query...> [--limit N] [--json] Search the saved index
//   evsearch watch                                  Daemon: FSEvents + autosave
//   evsearch stats                                  Show index statistics
//   evsearch volumes                                List detected volumes
//   evsearch help

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

let args = Array(CommandLine.arguments.dropFirst())

func parseFlag(_ name: String) -> String? {
    if let i = args.firstIndex(where: { $0 == name }), i + 1 < args.count {
        return args[i + 1]
    }
    return nil
}
func hasFlag(_ name: String) -> Bool { args.contains(name) }

var positional: [String] = []
var excludes: [String] = []
var i = 0
while i < args.count {
    let a = args[i]
    if a == "--exclude" {
        if i + 1 < args.count { excludes.append(args[i + 1]); i += 2; continue }
        fail("--exclude requires a value")
    }
    if a == "--limit" || a == "--json" || a == "--interval" {
        i += 1; continue // consumed by parseFlag lookups
    }
    if a.hasPrefix("--") { i += 1; continue }
    positional.append(a)
    i += 1
}

guard let command = positional.first else {
    print("""
    evsearch — Everything-style instant file search for macOS

    Usage:
      evsearch index [paths...] [--exclude NAME]   Build and save the index
                                                   (no paths = all volumes)
      evsearch search <query...> [--limit N] [--json]
      evsearch watch [--interval SECONDS]          Live daemon (FSEvents + autosave)
      evsearch stats                               Index statistics
      evsearch volumes                             List detected volumes
      evsearch help

    Search syntax (Everything-compatible subset):
      term terms          all terms must match (AND); * and ? wildcards
      "two words"         quoted phrase
      file: / folder:     type filter
      ext:jpg,png         extension filter
      size:>1mb           size range (>, <, >=, <=, a-b, bare = exact)
      dm:today            date modified (also dc:, da:) — today, yesterday,
                         last7, last30days, thisweek, >2024-01-01, a-b
      parent:X child:X path:X   folder filters
      empty:              empty files only
      regex:PATTERN       regex mode for all terms
      case: wholeword: wildcards:   matching flags
    """)
    exit(0)
}

let index = FileIndex()
let indexer = Indexer(extraExcludeNames: Set(excludes))

switch command {
case "help":
    print("see: evsearch help")

case "volumes":
    for v in indexer.listVolumes() {
        print(v.path)
    }

case "stats":
    let records = try? IndexStore.load()
    guard let records = records else {
        print("no saved index found (\(IndexStore.defaultURL.path))")
        exit(records == nil ? 1 : 0)
    }
    index.upsertAll(records)
    let s = index.stats()
    print("index: \(s.total) entries (\(s.files) files, \(s.dirs) folders)")
    print("store: \(IndexStore.defaultURL.path)")
    if let attrs = try? FileManager.default.attributesOfItem(atPath: IndexStore.defaultURL.path),
       let size = attrs[.size] as? Int {
        print("size: \(size / 1024 / 1024) MB")
    }

case "index":
    let paths: [URL]
    if positional.count > 1 {
        paths = positional.dropFirst().map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    } else {
        paths = indexer.listVolumes()
        if paths.isEmpty { fail("no volumes detected; pass explicit paths") }
    }
    print("indexing \(paths.count) root(s): " + paths.map(\.path).joined(separator: ", "))
    let start = Date()
    var lastReport = Date.distantPast
    indexer.onProgress = { p in
        let now = Date()
        if now.timeIntervalSince(lastReport) > 1.0 {
            lastReport = now
            FileHandle.standardError.write("\rscanned: \(p.filesScanned) files, \(p.dirsScanned) dirs — \(p.currentPath)   "
                .data(using: .utf8)!)
        }
    }
    indexer.scan(urls: paths, into: index)
    FileHandle.standardError.write(("\r" + String(repeating: " ", count: 80) + "\r").data(using: .utf8)!)
    let s = index.stats()
    let elapsed = Date().timeIntervalSince(start)
    print("indexed \(s.total) entries (\(s.files) files, \(s.dirs) folders) in \(String(format: "%.1f", elapsed))s")
    do {
        try IndexStore.save(index.allRecords())
        print("saved to \(IndexStore.defaultURL.path)")
    } catch {
        fail("save failed: \(error)")
    }

case "search":
    let queryText = positional.dropFirst().joined(separator: " ")
    let limit = Int(parseFlag("--limit") ?? "") ?? 100_000
    let records: [FileRecord]
    if IndexStore.exists() {
        records = (try? IndexStore.load()) ?? []
        if records.isEmpty {
            // Fall back to scanning the home folder on the fly
            let home = URL(fileURLWithPath: NSHomeDirectory())
            indexer.scan(urls: [home], into: index)
        } else {
            index.upsertAll(records)
        }
    } else {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        FileHandle.standardError.write("(no saved index; scanning \(home.path) — run 'evsearch index' for full results)\n".data(using: .utf8)!)
        indexer.scan(urls: [home], into: index)
    }
    guard !queryText.trimmingCharacters(in: .whitespaces).isEmpty else {
        fail("usage: evsearch search <query...>")
    }
    do {
        let query = try SearchQuery.parse(queryText)
        let result = SearchEngine().search(query, in: index, limit: limit)
        if hasFlag("--json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(Array(result.records.prefix(1000)))
            print(String(decoding: data, as: UTF8.self))
        } else {
            for r in result.records {
                print(r.path)
            }
            FileHandle.standardError.write(
                "-- \(result.totalMatched) match(es) in \(String(format: "%.0f", result.elapsed * 1000)) ms\n".data(using: .utf8)!)
        }
    } catch {
        fail("query error: \(error)")
    }

case "watch":
    let interval = Double(parseFlag("--interval") ?? "") ?? 60.0
    let records = (try? IndexStore.load()) ?? []
    index.upsertAll(records)
    if index.isEmpty {
        let rootsPaths = IndexRoots.load()
        let scanTargets: [URL] = rootsPaths.isEmpty
            ? indexer.listVolumes()
            : rootsPaths.map { URL(fileURLWithPath: $0) }
        print("empty index; scanning \(scanTargets.count) root(s) first...")
        indexer.scan(urls: scanTargets, into: index)
    }
    let applier = IndexChangeApplier(index: index)
    let rootsPaths = IndexRoots.load()
    let roots: [String] = rootsPaths.isEmpty
        ? indexer.listVolumes().map(\.path)
        : rootsPaths
    let monitor = FSEventsMonitor(paths: roots) { paths in
        applier.apply(paths: paths)
    }
    monitor.start()
    print("watching \(roots.count) root(s): \(roots.joined(separator: ", "))")
    print("autosaving every \(Int(interval))s — Ctrl-C to quit")
    // Autosave timer
    let saveTimer = DispatchSource.makeTimerSource(queue: .global())
    saveTimer.schedule(deadline: .now() + interval, repeating: interval)
    saveTimer.setEventHandler {
        do { try IndexStore.save(index.allRecords()) } catch {
            FileHandle.standardError.write("autosave failed: \(error)\n".data(using: .utf8)!)
        }
    }
    saveTimer.resume()
    // Run until SIGINT/SIGTERM (DispatchSource-based: C signal handlers
    // cannot capture context).
    let sem = DispatchSemaphore(value: 0)
    let sigSources: [DispatchSourceSignal] = [SIGINT, SIGTERM].map { sig in
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        src.setEventHandler { sem.signal() }
        signal(sig, SIG_IGN)
        src.resume()
        return src
    }
    _ = monitor
    _ = saveTimer
    sem.wait()
    sigSources.forEach { $0.cancel() }
    monitor.stop()
    saveTimer.cancel()
    try? IndexStore.save(index.allRecords())
    print("saved final index")

default:
    fail("unknown command '\(command)' — try: evsearch help")
}