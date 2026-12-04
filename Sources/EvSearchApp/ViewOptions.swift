import SwiftUI
import AppKit

/// View modes for the results area — the analogue of Everything's view menu
/// (Details / List / Small icons / Large icons). Persisted in UserDefaults.
enum MineViewMode: String, CaseIterable, Identifiable {
    case details
    case list
    case smallIcons
    case largeIcons

    var id: String { rawValue }

    /// Menu title shown in the View menu.
    var menuTitle: String {
        switch self {
        case .details:    return "Details"
        case .list:       return "List"
        case .smallIcons: return "Small Icons"
        case .largeIcons: return "Large Icons"
        }
    }

    /// Tooltip for the toolbar picker segment.
    var helpText: String {
        switch self {
        case .details:    return "Details view — click a column header to sort"
        case .list:       return "List view — name with size and modified date"
        case .smallIcons: return "Small icons view"
        case .largeIcons: return "Large icons view"
        }
    }

    /// SF Symbol shown in the toolbar segmented picker.
    var symbol: String {
        switch self {
        case .details:    return "list.bullet.rectangle"
        case .list:       return "list.bullet"
        case .smallIcons: return "square.grid.3x3"
        case .largeIcons: return "square.grid.2x2"
        }
    }

    /// Icon edge length used by the grid views.
    var iconSize: CGFloat {
        switch self {
        case .details, .list: return 0
        case .smallIcons:     return 32
        case .largeIcons:     return 64
        }
    }
}

/// Toggleable property columns for Details view — Everything's column picker
/// analogue. "Name" is always visible; the rest can be shown/hidden from the
/// View menu and are persisted in UserDefaults.
enum ResultColumn: String, CaseIterable, Identifiable {
    case parentPath
    case path
    case fileExtension
    case size
    case modified
    case created

    var id: String { rawValue }

    var title: String {
        switch self {
        case .parentPath:    return "Parent Path"
        case .path:          return "Path"
        case .fileExtension: return "Extension"
        case .size:          return "Size"
        case .modified:      return "Modified"
        case .created:       return "Created"
        }
    }

    /// Default visible set (v1.0 columns plus Created).
    static let defaultVisible: Set<ResultColumn> = [.parentPath, .size, .modified, .created]
}

/// Caches NSWorkspace file icons so the icon views don't hit Launch Services
/// repeatedly while scrolling (Everything renders its own thumbnails here;
/// we reuse the system icons, which is the macOS-native equivalent).
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()
    private var cache: [String: NSImage] = [:]
    private let lock = NSLock()

    func icon(for path: String) -> NSImage {
        lock.lock()
        defer { lock.unlock() }
        if let img = cache[path] { return img }
        // Returns the folder icon for directories, the generic document icon
        // for missing paths — never throws.
        let img = NSWorkspace.shared.icon(forFile: path)
        cache[path] = img
        return img
    }
}