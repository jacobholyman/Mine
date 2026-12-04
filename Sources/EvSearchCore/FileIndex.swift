import Foundation

/// Thread-safe in-memory file database — the macOS analogue of Everything's
/// DB engine. Mirrors the Windows original's design: an in-memory table of
/// file records updated incrementally (USN journal there, FSEvents here)
/// and scanned linearly at query time with fast lower-cased matching.
///
/// Storage: a `records` array for linear scans plus a `positions` map for
/// O(1) path lookup, insert, and swap-remove deletion.
public final class FileIndex {
    private let lock = NSLock()
    private var records: [FileRecord] = []
    private var positions: [String: Int] = [:]

    public init() {}

    /// Insert or update a record. O(1) amortised.
    public func upsert(_ record: FileRecord) {
        lock.lock()
        if let idx = positions[record.path], idx < records.count {
            records[idx] = record
        } else {
            positions[record.path] = records.count
            records.append(record)
        }
        lock.unlock()
    }

    /// Batch insert (fewer lock acquisitions during scans).
    public func upsertAll(_ newRecords: [FileRecord]) {
        lock.lock()
        for record in newRecords {
            if let idx = positions[record.path], idx < records.count {
                records[idx] = record
            } else {
                positions[record.path] = records.count
                records.append(record)
            }
        }
        lock.unlock()
    }

    /// Remove a record by full path (swap-remove, O(1)).
    /// Returns true if it existed.
    @discardableResult
    public func remove(path: String) -> Bool {
        lock.lock()
        guard let idx = positions[path], idx < records.count else {
            lock.unlock()
            return false
        }
        positions.removeValue(forKey: path)
        let last = records.count - 1
        if idx != last {
            records[idx] = records[last]
            positions[records[idx].path] = idx
        }
        records.removeLast()
        lock.unlock()
        return true
    }

    /// Remove a record and every entry whose path lies under it
    /// (used when a directory is deleted — FSEvents only reports the folder).
    @discardableResult
    public func removeTree(path: String) -> Int {
        lock.lock()
        let prefix = path.hasSuffix("/") ? path : path + "/"
        var removed = 0
        var i = 0
        while i < records.count {
            let p = records[i].path
            if p == path || p.hasPrefix(prefix) {
                positions.removeValue(forKey: p)
                let last = records.count - 1
                if i != last {
                    records[i] = records[last]
                    positions[records[i].path] = i
                }
                records.removeLast()
                removed += 1
                // don't advance i: the swapped-in record needs checking
            } else {
                i += 1
            }
        }
        lock.unlock()
        return removed
    }

    /// Snapshot of all records for scanning (array copy is O(1) COW).
    public func allRecords() -> [FileRecord] {
        lock.lock()
        let snapshot = records
        lock.unlock()
        return snapshot
    }

    public func record(path: String) -> FileRecord? {
        lock.lock()
        let idx = positions[path]
        let r = idx.flatMap { $0 < records.count ? records[$0] : nil }
        lock.unlock()
        return r
    }

    public func contains(path: String) -> Bool {
        lock.lock()
        let idx = positions[path]
        let exists = idx != nil && idx! < records.count
        lock.unlock()
        return exists
    }

    public var count: Int {
        lock.lock()
        let c = records.count
        lock.unlock()
        return c
    }

    public var isEmpty: Bool { count == 0 }

    public func stats() -> (files: Int, dirs: Int, total: Int) {
        let snapshot = allRecords()
        var files = 0, dirs = 0
        for r in snapshot {
            if r.isDirectory { dirs += 1 } else { files += 1 }
        }
        return (files, dirs, snapshot.count)
    }

    /// Replace the entire contents (used by "rebuild index").
    public func removeAll() {
        lock.lock()
        positions.removeAll()
        records.removeAll()
        lock.unlock()
    }
}