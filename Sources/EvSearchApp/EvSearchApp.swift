import SwiftUI
import EvSearchCore
import AppKit

/// Mine — an Everything-style instant file search for macOS.
///
/// Architecture mirrors the Windows original:
/// - in-memory file index (Everything.db analogue -> IndexStore binary file)
/// - initial full scan of registered roots (FindFirstFileW enumeration analogue)
/// - live incremental updates (NTFS USN journal -> FSEvents)
/// - search-as-you-type against the in-memory table
/// - menu-bar status item keeps the app resident when windows are closed
@main
struct MineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = SearchModel()

    var body: some Scene {
        WindowGroup("Mine", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 700, minHeight: 420)
                .task {
                    model.onAppear()
                }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Add Folders to Index…") {
                    model.chooseFoldersToAdd()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Reindex All Roots") {
                    model.rebuildIndex()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Toggle(isOn: Binding(
                    get: { model.watchEnabled },
                    set: { model.watchEnabled = $0 }
                )) {
                    Text("Watch for Changes")
                }
            }
            CommandMenu("View") {
                Picker("View Mode", selection: Binding(
                    get: { model.viewMode },
                    set: { model.viewMode = $0 }
                )) {
                    ForEach(MineViewMode.allCases) { mode in
                        Text(mode.menuTitle).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                ForEach(ResultColumn.allCases) { column in
                    Toggle(isOn: Binding(
                        get: { model.visibleColumns.contains(column) },
                        set: { model.toggleColumn(column, visible: $0) }
                    )) {
                        Text(column.title)
                    }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Mine Help") {
                    MainWindowController.openHelpWindow()
                }
                .keyboardShortcut("?", modifiers: [.command])
                .help("Search syntax, view modes, sorting and shortcuts")
            }
        }
        Window("Mine Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 640, height: 600)
        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar status item: persists after windows are closed.
        _ = MenuBarManager.shared
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // Everything keeps running in the tray; Mine lives in the menu bar
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Save the index on quit (Everything saves Everything.db on exit).
        SearchModel.shared?.saveIndexNow()
    }
}