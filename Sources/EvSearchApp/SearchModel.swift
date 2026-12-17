import SwiftUI
import EvSearchCore
import AppKit

/// Owns the index, indexer, watcher and search state for the GUI.
@MainActor
final class SearchModel: ObservableObject {
    static weak var shared: SearchModel?

    // Index & engine
    let index = FileIndex()
    let indexer = Indexer()
    let engine = SearchEngine()
    private var monitor: FSEventsMonitor?
    private var applier: IndexChangeApplier?

    // Search state
    @Published var queryText: String = ""
    @Published private(set) var results: [FileRecord] = []
    @Published private(set) var totalMatched: Int = 0
    @Published private(set) var searchMillis: Double = 0
    @Published private(set) var lastIndexError: String?
    @Published private(set) var indexStats: (files: Int, dirs: Int, total: Int) = (0, 0, 0)
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var scanProgress: String = ""
    @Published var watchEnabled: Bool = true {
        didSet { if oldValue != watchEnabled { watchEnabled ? startWatcher() : stopWatcher() } }
    }
    @Published private(set) var statusMessage: String = ""

    /// Results view mode (Everything's view menu analogue). Persisted.
    @Published var viewMode: MineViewMode = .details {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "mine.viewMode") }
    }
    /// Which property columns are visible in Details view. Persisted.
    @Published var visibleColumns: Set<ResultColumn> = Set(ResultColumn.defaultVisible) {
        didSet {
            UserDefaults.standard.set(visibleColumns.map(\.rawValue).sorted(), forKey: "mine.visibleColumns")
        }
    }

    func toggleColumn(_ column: ResultColumn, visible: Bool) {
        if visible { visibleColumns.insert(column) } else { visibleColumns.remove(column) }
    }

    /// Registered top-level index roots (Everything's "index files/folders" list).
    @Published private(set) var roots: [String] = []

    private var searchTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var didInitialLoad = false

    init() {
        SearchModel.shared = self
        if let raw = UserDefaults.standard.string(forKey: "mine.viewMode") {
            viewMode = MineViewMode(rawValue: raw) ?? .details
        }
        if let stored = UserDefaults.standard.stringArray(forKey: "mine.visibleColumns") {
            let set = Set(stored.compactMap { ResultColumn(rawValue: $0) })
            if !set.isEmpty { visibleColumns = set }
        }
        roots = IndexRoots.load()
        loadExcludesFile()
    }

    // MARK: - Lifecycle

    func onAppear() {
        guard !didInitialLoad else { return }
        didInitialLoad = true
        // Always load any saved index (may have been built via CLI).
        if IndexStore.exists() {
            loadSavedIndex()
        }
        if roots.isEmpty {
            statusMessage = "인덱스 루트가 없습니다 — 설정(⌘,)에서 최상위 디렉토리를 등록하세요."
        } else if watchEnabled {
            startWatcher()
        }
    }

    func saveIndexNow() {
        let records = index.allRecords()
        DispatchQueue.global(qos: .utility).async {
            try? IndexStore.save(records)
        }
    }

    // MARK: - Index loading / building

    private func loadSavedIndex() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let records = try IndexStore.load()
                self.index.removeAll()
                self.index.upsertAll(records)
                let stats = self.index.stats()
                DispatchQueue.main.async {
                    self.indexStats = stats
                    self.statusMessage = "저장된 인덱스에서 \(stats.total)개 항목을 로드했습니다."
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = "저장된 인덱스를 로드할 수 없습니다: \(error)"
                }
            }
        }
    }

    /// Rescan all registered roots (Everything's "Reindex" analogue).
    func rebuildIndex() {
        guard !roots.isEmpty else {
            statusMessage = "등록된 루트가 없습니다 — 설정(⌘,)에서 폴더를 추가하세요."
            return
        }
        startScan(urls: roots.map { URL(fileURLWithPath: $0) })
    }

    /// Everything's "Add Folder to Index…" — enforces top-level registration.
    func chooseFoldersToAdd() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "등록"
        panel.message = "검색할 최상위 디렉토리를 선택하세요 (이미 등록된 폴더의 하위 폴더는 등록할 수 없습니다)"
        panel.begin { [weak self] response in
            guard response == .OK, let self = self else { return }
            self.addRoots(panel.urls)
        }
    }

    /// Register roots (top-level enforcement), scan them, and watch them.
    func addRoots(_ urls: [URL]) {
        var rejected: [String] = []
        var added: [String] = []
        var subsumeNotes: [String] = []
        for url in urls {
            switch IndexRoots.add(url, to: &roots) {
            case .added(let path):
                added.append(path)
            case .rejectedNested(let existing):
                rejected.append("\(url.path)\n→ 이미 등록된 루트의 하위 폴더입니다: \(existing)")
            case .rejectedDuplicate:
                rejected.append("\(url.path)\n→ 이미 등록되어 있습니다.")
            case .addedSubsumingChildren(let path, let subsumed):
                added.append(path)
                subsumeNotes.append("\(path) 등록으로 하위 루트 \(subsumed.count)개가 통합됨")
            }
        }
        var messages: [String] = []
        if !added.isEmpty { messages.append("\(added.count)개 루트 등록: " + added.joined(separator: ", ")) }
        if !subsumeNotes.isEmpty { messages.append(subsumeNotes.joined(separator: "; ")) }
        if !rejected.isEmpty { messages.append("등록 거부: " + rejected.joined(separator: " | ")) }
        statusMessage = messages.joined(separator: " — ")

        guard !added.isEmpty else { return }
        startScan(urls: added.map { URL(fileURLWithPath: $0) })
        // Roots changed: restart the watcher so it covers the new roots.
        stopWatcher()
        if watchEnabled { startWatcher() }
    }

    func removeRoot(_ path: String) {
        IndexRoots.remove(path, from: &roots)
        // Drop the root's subtree from the index.
        index.removeTree(path: path)
        index.remove(path: path)
        statusMessage = "루트 제거됨: \(path)"
        stopWatcher()
        if watchEnabled && !roots.isEmpty { startWatcher() }
        saveIndexNow()
    }

    func startScan(urls: [URL]) {
        guard !urls.isEmpty else {
            statusMessage = "선택된 폴더가 없습니다."
            return
        }
        scanTask?.cancel()
        isScanning = true
        scanProgress = "starting…"
        statusMessage = "인덱싱 중: \(urls.count)개 루트…"
        let ix = index
        let prog: (Indexer.Progress) -> Void = { [weak self] p in
            let t = Task { @MainActor in
                self?.scanProgress = "\(p.filesScanned) files, \(p.dirsScanned) dirs — \(p.currentPath)"
            }
            _ = t
        }
        scanTask = Task.detached(priority: .utility) { [weak self] in
            self?.indexer.onProgress = prog
            self?.indexer.scan(urls: urls, into: ix)
            self?.indexer.onProgress = nil
            let stats = ix.stats()
            await MainActor.run {
                self?.isScanning = false
                self?.indexStats = stats
                self?.scanProgress = ""
                self?.statusMessage = "\(stats.total)개 항목 인덱싱 완료 (\(stats.files) files, \(stats.dirs) folders)."
                self?.saveIndexNow()
            }
        }
    }

    // MARK: - Watch (FSEvents)

    private func startWatcher() {
        guard monitor == nil else { return }
        guard !roots.isEmpty else { return }
        let ix = index
        let ap = IndexChangeApplier(index: ix)
        let paths = roots
        let m = FSEventsMonitor(paths: paths) { paths in
            ap.apply(paths: paths)
        }
        monitor = m
        applier = ap
        // FSEventStreamCreate opens every watched path and can block
        // indefinitely (TCC permission checks on protected folders such as
        // ~/Downloads stall the syscall) — keep it off the main thread so
        // the UI stays responsive and any permission prompt can appear.
        DispatchQueue.global(qos: .utility).async {
            m.start()
        }
    }

    func stopWatcher() {
        monitor?.stop()
        monitor = nil
        applier = nil
    }

    // MARK: - Search (search-as-you-type)

    /// Called on every query-text change; debounced 120 ms, runs off-main.
    func queryChanged() {
        searchTask?.cancel()
        let text = queryText
        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            if Task.isCancelled { return }
            guard let self = self else { return }
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                await MainActor.run {
                    self.results = []
                    self.totalMatched = 0
                    self.searchMillis = 0
                    self.lastIndexError = nil
                }
                return
            }
            do {
                let query = try SearchQuery.parse(text)
                let result = self.engine.search(query, in: self.index,
                                                isCancelled: { Task.isCancelled })
                if Task.isCancelled { return }
                await MainActor.run {
                    self.results = result.records
                    self.totalMatched = result.totalMatched
                    self.searchMillis = result.elapsed * 1000
                    self.lastIndexError = nil
                }
            } catch {
                await MainActor.run {
                    self.lastIndexError = "\(error)"
                    self.results = []
                    self.totalMatched = 0
                }
            }
        }
    }

    // MARK: - Result actions

    func open(_ record: FileRecord) {
        NSWorkspace.shared.open(record.url)
    }

    func revealInFinder(_ record: FileRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([record.url])
    }

    func copyPath(_ record: FileRecord) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(record.path, forType: .string)
    }

    func copyName(_ record: FileRecord) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(record.name, forType: .string)
    }

    // MARK: - Excludes file (Everything's Tools ▸ Options ▸ Excludes analogue)

    private func loadExcludesFile() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let url = appSupport.appendingPathComponent("Mine/excludes.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var names = Set<String>()
        var prefixes: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            if t.contains("/") { prefixes.append(t) } else { names.insert(t) }
        }
        if !names.isEmpty || !prefixes.isEmpty {
            indexer.addExcludes(names: names, prefixes: prefixes)
        }
    }
}