import AppKit
import SwiftUI

/// Captures the SwiftUI `openWindow` action so AppKit-side code
/// (the status-item handler) can (re)open the main window.
enum MainWindowController {
    static var openWindowAction: OpenWindowAction?
    /// Captured SwiftUI scene action for opening the Settings window
    /// (the reliable alternative to the sendAction selector hack).
    static var openSettingsAction: OpenSettingsAction?

    static func toggleMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            w.orderOut(nil)
        } else {
            openWindowAction?(id: "main")
        }
    }

    /// Opens (or raises) the in-app Help window. Uses the same captured
    /// openWindow action as the main window — valid for the app's lifetime.
    static func openHelpWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindowAction?(id: "help")
    }
}

/// Menu-bar (status item) controller — the analogue of Everything's tray
/// icon. The app keeps running with the icon in the menu bar (clock area)
/// even after all windows are closed.
/// - Left click: toggle the search window
/// - Right click (or ⌃-click): dropdown menu
@MainActor
final class MenuBarManager: NSObject, NSMenuDelegate {
    static let shared = MenuBarManager()
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private override init() {
        super.init()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Mine") {
                img.isTemplate = true // adapts to light/dark menu bars
                button.image = img
            }
            button.action = #selector(statusClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        menu.delegate = self
    }

    @objc private func statusClicked() {
        guard let event = NSApp.currentEvent else {
            MainWindowController.toggleMainWindow()
            return
        }
        let isRightClick = event.type == .rightMouseUp ||
            (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if isRightClick {
            // Temporarily attach the menu so it anchors correctly below
            // the status item; menuDidClose detaches it again.
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            MainWindowController.toggleMainWindow()
        }
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil // restore left-click action routing
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let model = SearchModel.shared

        // Info header: index size
        let count = model?.indexStats.total ?? 0
        let info = NSMenuItem(title: "인덱스됨: \(count.formatted())개", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "검색 창 열기/숨기기", action: #selector(openWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let addItems = NSMenuItem(title: "폴더 추가…", action: #selector(addFolders), keyEquivalent: "")
        addItems.target = self
        menu.addItem(addItems)

        let reindex = NSMenuItem(title: "모든 루트 재인덱싱", action: #selector(reindexAll), keyEquivalent: "")
        reindex.target = self
        reindex.isEnabled = !(model?.isScanning ?? false)
        menu.addItem(reindex)

        let watch = NSMenuItem(title: "실시간 감시 (FSEvents)", action: #selector(toggleWatch), keyEquivalent: "")
        watch.target = self
        watch.state = (model?.watchEnabled ?? false) ? .on : .off
        menu.addItem(watch)

        menu.addItem(.separator())

        let help = NSMenuItem(title: "도움말", action: #selector(openHelp), keyEquivalent: "")
        help.target = self
        menu.addItem(help)

        let settings = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Mine 종료", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: - Menu actions

    @objc private func openWindow() {
        NSApp.activate(ignoringOtherApps: true)
        MainWindowController.openWindowAction?(id: "main")
    }

    @objc private func addFolders() {
        NSApp.activate(ignoringOtherApps: true)
        SearchModel.shared?.chooseFoldersToAdd()
    }

    @objc private func reindexAll() {
        SearchModel.shared?.rebuildIndex()
    }

    @objc private func toggleWatch() {
        if let model = SearchModel.shared {
            model.watchEnabled.toggle()
        }
    }

    @objc private func openHelp() {
        MainWindowController.openHelpWindow()
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        // Preferred: the captured SwiftUI scene action (macOS 14+). The legacy
        // NSApp.sendAction(Selector("showSettingsWindow:")) hack fails silently
        // when the app has no key window (menu-bar-resident state), so use it
        // only as a fallback.
        if let openSettingsAction = MainWindowController.openSettingsAction {
            openSettingsAction()
            return
        }
        // macOS 14+: showSettingsWindow: (older: showPreferencesWindow:)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}