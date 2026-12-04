import Foundation

/// Persistence + validation for user-registered index roots.
///
/// Everything registers whole drives/folders as index roots and keeps them
/// across restarts; this stores the equivalent list (top-level directories
/// only — nested additions are rejected, parent additions subsume children).
public enum IndexRoots {

    public static var storeURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Mine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("roots.json")
    }

    public static func load() -> [String] {
        guard let data = try? Data(contentsOf: storeURL),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return arr.filter { !$0.isEmpty }
    }

    public static func save(_ roots: [String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: roots, options: [.prettyPrinted]) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    /// Normalize a path for root comparison: resolve symlinks, strip
    /// trailing slashes.
    public static func normalize(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// Is `child` strictly inside `parent`?
    public static func isUnder(_ child: String, _ parent: String) -> Bool {
        if parent == "/" { return child != "/" }
        return child.hasPrefix(parent + "/")
    }

    public enum AddResult {
        case added(String)
        /// New root is inside an existing root — rejected.
        case rejectedNested(existing: String)
        /// New root is already registered.
        case rejectedDuplicate
        /// Existing roots were subsumed by this new parent root.
        case addedSubsumingChildren(String, subsumed: [String])
    }

    /// Add a root with top-level enforcement. Mutates `roots` in place.
    public static func add(_ url: URL, to roots: inout [String]) -> AddResult {
        let path = normalize(url.path)
        guard FileManager.default.fileExists(atPath: path) else {
            return .rejectedDuplicate // shouldn't happen; panel validates
        }
        if roots.contains(path) {
            return .rejectedDuplicate
        }
        // Nested under an existing root? Reject — the root already covers it.
        for existing in roots where isUnder(path, existing) {
            return .rejectedNested(existing: existing)
        }
        // Parent of existing roots? Those become redundant.
        let subsumed = roots.filter { isUnder($0, path) }
        roots.removeAll { subsumed.contains($0) }
        roots.append(path)
        save(roots)
        if subsumed.isEmpty {
            return .added(path)
        }
        return .addedSubsumingChildren(path, subsumed: subsumed)
    }

    public static func remove(_ path: String, from roots: inout [String]) {
        let normalized = normalize(path)
        roots.removeAll { $0 == normalized }
        save(roots)
    }
}