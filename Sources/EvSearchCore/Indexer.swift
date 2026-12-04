import Foundation

/// Builds the file index: initial full scan (Everything's FindFirstFile/
/// FindNextFile enumeration analogue) plus volume discovery.
///
/// macOS specifics handled here:
/// - APFS dual-volume layout: `/` (system) and `/System/Volumes/Data`
///   (user data) are separate mounted volumes; scanning `/` must skip
///   `/System/Volumes/` to avoid double-indexing everything.
/// - `/Volumes/<Boot>` is a symlink to `/`; resolved-path dedupe prevents
///   scanning the same volume twice.
public final class Indexer {

    public struct Progress {
        public var filesScanned: Int
        public var dirsScanned: Int
        public var currentPath: String
        public var errors: Int
    }

    public var onProgress: ((Progress) -> Void)?
    private var cancelled = false
    private let cancelLock = NSLock()

    /// Directory names never descended into (system noise).
    public static let defaultExcludeNames: Set<String> = [
        ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100",
        ".TemporaryItems", ".IAPrivateCache", ".vol", ".apfs", "lost+found",
        ".DocumentRevision", ".PKInstallSandboxManager", ".PKInstallSandboxManager-SystemSoftware",
    ]

    /// Path prefixes never scanned.
    public static let defaultExcludePrefixes: [String] = [
        "/private/var/folders",
        "/private/var/db",
        "/private/var/tmp",
        "/dev",
        "/Network",
        "/.DocumentRevisions-V100",
    ]

    private var excludeNames: Set<String>
    private var excludePrefixes: [String]

    public init(extraExcludeNames: Set<String> = [], extraExcludePrefixes: [String] = []) {
        self.excludeNames = Indexer.defaultExcludeNames.union(extraExcludeNames)
        self.excludePrefixes = Indexer.defaultExcludePrefixes + extraExcludePrefixes
    }

    /// Add user-configured excludes (Everything's Tools ▸ Options ▸ Excludes).
    public func addExcludes(names: Set<String>, prefixes: [String]) {
        excludeNames.formUnion(names)
        excludePrefixes.append(contentsOf: prefixes)
    }

    public func cancel() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }

    private var isCancelled: Bool {
        cancelLock.lock()
        let c = cancelled
        cancelLock.unlock()
        return c
    }

    // MARK: - Volume discovery

    /// All browsable mounted volumes, deduplicated, system volume first.
    /// Mirrors Everything's GetDriveType/GetLogicalDrives enumeration.
    public func listVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsBrowsableKey, .volumeIsRootFileSystemKey, .volumeNameKey]
        guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                                  options: [.skipHiddenVolumes]) else {
            return []
        }
        var seen = Set<String>()
        var result: [URL] = []
        var dataVolume: URL?

        for url in volumes {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            let path = resolved.path
            if seen.contains(path) { continue }

            if path == "/System/Volumes/Data" {
                dataVolume = url
                seen.insert(path)
                continue // appended after root
            }
            if path == "/" {
                seen.insert(path)
                result.append(url)
                continue
            }
            seen.insert(path)
            result.append(url)
        }
        if let dv = dataVolume {
            // Keep order: root, data, others
            if let idx = result.firstIndex(where: { $0.path == "/" }) {
                result.insert(dv, at: idx + 1)
            } else {
                result.append(dv)
            }
        }
        return result
    }

    // MARK: - Scanning

    /// Scan specific folder URLs (user-chosen roots) — parallelised across
    /// a worker pool (Everything's initial scan is likewise multi-threaded;
    /// single-threaded FileManager enumeration was the main speed bottleneck).
    public func scan(urls: [URL], into index: FileIndex) {
        cancelLock.lock(); cancelled = false; cancelLock.unlock()

        let workerCount = min(ProcessInfo.processInfo.activeProcessorCount, 8)
        var queue: [URL] = urls
        var visited: Set<String> = []
        let lock = NSLock()
        var files = 0, dirs = 0, errors = 0
        var lastReport = Date.distantPast

        func popNext() -> URL? {
            lock.lock(); defer { lock.unlock() }
            guard !queue.isEmpty else { return nil }
            return queue.removeFirst()
        }

        func pushSubdir(_ url: URL) {
            let path = url.standardizedFileURL.path
            lock.lock()
            if !visited.contains(path) {
                visited.insert(path)
                queue.append(url)
            }
            lock.unlock()
        }

        func report(_ current: String) {
            let now = Date()
            lock.lock()
            if now.timeIntervalSince(lastReport) > 1.0 {
                lastReport = now
                let (f, d, e) = (files, dirs, errors)
                lock.unlock()
                onProgress?(Progress(filesScanned: f, dirsScanned: d, currentPath: current, errors: e))
                return
            }
            lock.unlock()
        }

        DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
            let fm = FileManager.default
            let props: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey,
                                           .contentModificationDateKey, .creationDateKey, .isSymbolicLinkKey]
            let keySet = Set(props)
            var batch: [FileRecord] = []
            batch.reserveCapacity(4096)

            func flush() {
                // batch is worker-local; FileIndex has its own lock.
                if !batch.isEmpty {
                    index.upsertAll(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }

            while !isCancelled {
                guard let dir = popNext() else { break }
                let dirPath = dir.standardizedFileURL.path

                // Skip excluded subtrees (labeled break — plain `continue`
                // would only advance the prefix loop, not skip the directory).
                var excluded = false
                for prefix in excludePrefixes where dirPath == prefix || dirPath.hasPrefix(prefix + "/") {
                    excluded = true
                    break
                }
                if excluded { continue }
                let dirName = (dirPath as NSString).lastPathComponent
                if excludeNames.contains(dirName) { continue }

                guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: props, options: []) else {
                    lock.lock(); errors += 1; lock.unlock()
                    continue
                }

                var localFiles = 0
                for entry in entries {
                    if isCancelled { break }
                    let values = try? entry.resourceValues(forKeys: keySet)
                    let isDir = values?.isDirectory ?? false
                    let isSymlink = values?.isSymbolicLink ?? false
                    if isSymlink {
                        // Do not follow symlinks; index the link itself.
                        localFiles += 1
                        batch.append(makeRecord(entry, isDirectory: false, values: values))
                    } else if isDir {
                        lock.lock(); dirs += 1; lock.unlock()
                        batch.append(makeRecord(entry, isDirectory: true, values: values))
                        pushSubdir(entry)
                    } else {
                        localFiles += 1
                        batch.append(makeRecord(entry, isDirectory: false, values: values))
                    }
                    if batch.count >= 4096 { flush() }
                }
                lock.lock(); files += localFiles; lock.unlock()
                flush()
                report(dirPath)
            }
            flush()
        }

        reportProgress(files: files, dirs: dirs, errors: errors, current: "")
    }

    private func makeRecord(_ url: URL, isDirectory: Bool, values: URLResourceValues?) -> FileRecord {
        FileRecord(
            path: url.path,
            size: isDirectory ? 0 : (values?.fileSize ?? 0),
            isDirectory: isDirectory,
            modifiedDate: values?.contentModificationDate,
            createdDate: values?.creationDate
        )
    }

    private func reportProgress(files: Int, dirs: Int, errors: Int, current: String) {
        onProgress?(Progress(filesScanned: files, dirsScanned: dirs, currentPath: current, errors: errors))
    }
}