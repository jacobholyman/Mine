import Foundation
import CoreServices

/// Live filesystem watcher — the macOS analogue of Everything's NTFS USN
/// journal monitoring thread (`_db_monitor_ntfs_process_usn_records`).
/// FSEvents is the kernel-level change-notification service on macOS and
/// plays exactly the same role: it reports paths whose contents changed,
/// which we translate into index upserts/removals.
public final class FSEventsMonitor {

    public private(set) var isRunning = false
    private var stream: FSEventStreamRef?
    private let queue: DispatchQueue
    private let handler: ([String]) -> Void
    private let paths: [String]
    private let latency: CFTimeInterval
    private var pending: [String] = []
    private let pendingLock = NSLock()
    private var flushTimer: DispatchSourceTimer?

    /// Guards `stream` against concurrent start/stop, and the generation
    /// counter invalidates an in-flight `start()` whose `FSEventStreamCreate`
    /// is still blocked (see start() below).
    private let stateLock = NSLock()
    private var startGeneration = 0

    /// - Parameters:
    ///   - paths: roots to watch (typically the indexed volume roots).
    ///   - latency: event coalescing latency in seconds (Everything's
    ///     monitor_update_delay analogue).
    ///   - handler: called with batches of changed paths on a background queue.
    public init(paths: [String], latency: CFTimeInterval = 1.0,
                handler: @escaping ([String]) -> Void) {
        self.paths = paths
        self.handler = handler
        self.latency = latency
        self.queue = DispatchQueue(label: "evsearch.fsevents", qos: .utility)
    }

    /// Creates and starts the stream. NOTE: `FSEventStreamCreate` can block
    /// for a long time (it opens every watched path; TCC permission checks
    /// on protected folders like ~/Downloads can stall it indefinitely), so
    /// callers must NOT invoke this on the main thread — SearchModel
    /// dispatches it to a utility queue.
    public func start() {
        stateLock.lock()
        guard stream == nil, !paths.isEmpty else { stateLock.unlock(); return }
        startGeneration += 1
        let generation = startGeneration
        stateLock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info = info else { return }
            let monitor = Unmanaged<FSEventsMonitor>.fromOpaque(info).takeUnretainedValue()
            monitor.handleRawEvents(numEvents: numEvents, eventPaths: eventPaths)
        }
        guard let s = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        ) else { return }

        stateLock.lock()
        guard generation == startGeneration else {
            // stop() arrived while creation was blocked — drop this stream.
            stateLock.unlock()
            FSEventStreamRelease(s)
            return
        }
        stream = s
        stateLock.unlock()

        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        isRunning = true
        startFlushTimer()
    }

    public func stop() {
        stateLock.lock()
        // Invalidate any in-flight start() so its blocked creation is
        // discarded instead of leaking a running stream.
        startGeneration += 1
        let s = stream
        stream = nil
        stateLock.unlock()
        guard let s = s else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        isRunning = false
        flushTimer?.cancel()
        flushTimer = nil
        flushPending()
    }

    /// Extract paths from the raw FSEvents callback pointer.
    /// With kFSEventStreamCreateFlagUseCFTypes the pointer is a CFArray of
    /// CFStrings (verified empirically against the live API).
    private func handleRawEvents(numEvents: Int, eventPaths: UnsafeMutableRawPointer) {
        let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
        let count = CFArrayGetCount(cfArray)
        var out: [String] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            guard let elem = CFArrayGetValueAtIndex(cfArray, i) else { continue }
            let str = unsafeBitCast(elem, to: CFString.self)
            if let s = str as String? {
                out.append(s)
            }
        }
        pendingLock.lock()
        pending.append(contentsOf: out)
        pendingLock.unlock()
    }

    /// Coalesce events on a timer (Everything batches USN reads similarly).
    private func startFlushTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            self?.flushPending()
        }
        flushTimer = timer
        timer.resume()
    }

    private func flushPending() {
        pendingLock.lock()
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        pendingLock.unlock()
        if !batch.isEmpty {
            handler(batch)
        }
    }
}

/// Applies FSEvents path batches to a FileIndex.
///
/// Important FSEvents characteristic (unlike Windows' USN journal, which
/// reports individual files): events are delivered at *directory*
/// granularity — creating `docs/foo.txt` produces an event for `docs/`.
/// So directory events trigger a rescan-and-diff of that directory:
/// children that exist on disk get upserted, indexed children that no
/// longer exist get removed.
public final class IndexChangeApplier {
    private let index: FileIndex
    private let fm = FileManager.default
    /// Per-directory debounce so a burst of events doesn't rescan repeatedly.
    private var lastRescan: [String: Date] = [:]
    private let rescanInterval: TimeInterval = 0.4

    public init(index: FileIndex) {
        self.index = index
    }

    /// Normalize an event path: strip trailing slash (FSEvents appends "/"
    /// for directory events; the index stores paths without it).
    private func normalized(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    public func apply(paths: [String]) {
        for rawPath in paths {
            let path = normalized(rawPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
                // Gone: drop it (and any stale subtree entries).
                index.removeTree(path: path)
                lastRescan.removeValue(forKey: path)
                continue
            }
            if isDir.boolValue {
                rescanDirectory(path)
            } else {
                upsertEntry(at: path)
            }
        }
    }

    private func rescanDirectory(_ dirPath: String) {
        let now = Date()
        if let last = lastRescan[dirPath], now.timeIntervalSince(last) < rescanInterval {
            return
        }
        lastRescan[dirPath] = now

        let props: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey,
                                       .contentModificationDateKey, .creationDateKey, .isSymbolicLinkKey]
        guard let entries = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dirPath),
                                                        includingPropertiesForKeys: props, options: []) else {
            return
        }
        var seenNames = Set<String>()
        for entry in entries {
            seenNames.insert(entry.lastPathComponent)
            upsertEntry(at: entry.path)
        }
        // Remove indexed direct children that no longer exist on disk.
        let stale = index.allRecords().filter { record in
            record.parentPath == dirPath && !seenNames.contains(record.name)
        }
        for record in stale {
            index.remove(path: record.path)
        }
        // Refresh the directory's own record (mtime changed).
        upsertEntry(at: dirPath)
    }

    private func upsertEntry(at path: String) {
        let props: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey,
                                       .contentModificationDateKey, .creationDateKey, .isSymbolicLinkKey]
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: Set(props))
        var isDir: ObjCBool = false
        fm.fileExists(atPath: path, isDirectory: &isDir)
        let isSymlink = values?.isSymbolicLink ?? false
        let record = FileRecord(
            path: path,
            size: (isDir.boolValue && !isSymlink) ? 0 : (values?.fileSize ?? 0),
            isDirectory: isDir.boolValue && !isSymlink,
            modifiedDate: values?.contentModificationDate,
            createdDate: values?.creationDate
        )
        index.upsert(record)
    }
}