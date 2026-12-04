import SwiftUI

/// In-app help window — opened from Help ▸ Mine Help (⌘?) or the menu-bar
/// dropdown. Everything's help is a web page; Mine ships this native window
/// so help works offline.
struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                intro
                section("Search syntax", syntaxGrid)
                section("Search flags", flagsGrid)
                section("View modes", viewsText)
                section("Sorting", sortingText)
                section("Keyboard & mouse", shortcutsGrid)
                section("About", aboutText)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 560, minHeight: 420)
    }

    // MARK: - Sections

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mine Help")
                .font(.title.bold())
            Text("Mine is an instant file search for macOS, a native reimplementation of the "
                 + "concept behind Everything®. Register top-level folders to index them, then "
                 + "type in the search box — results appear as you search. Closing the window "
                 + "does not quit the app: it stays resident in the menu bar.")
                .foregroundStyle(.secondary)
        }
    }

    private func section(_ title: String, _ content: some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content
        }
    }

    // MARK: - Syntax

    private var syntaxGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            syntaxRow("report", "names containing “report” — several words all must match (AND)")
            syntaxRow("\"quarterly report\"", "an exact phrase (double quotes)")
            syntaxRow("*.pdf", "wildcards: * (any run) and ? (one character)")
            syntaxRow("file:  /  folder:", "restrict to files / folders (file:false means folders)")
            syntaxRow("ext:jpg,png", "by extension (comma-separated list)")
            syntaxRow("size:>1mb", "size range — >, <, >=, <=, or a-b range; units b, kb, mb, gb, tb")
            syntaxRow("size:100kb-2mb", "sizes between 100 KB and 2 MB")
            syntaxRow("dm:last7", "modified date — today, yesterday, last7, pastmonth, 2026-01-01, a-b range")
            syntaxRow("dc:today  /  da:last30", "created date / accessed date")
            syntaxRow("parent:Documents", "parent path contains “Documents”")
            syntaxRow("child:Reports", "a direct child of the folder “Reports”")
            syntaxRow("path:/Users/jacob", "full path contains the text")
            syntaxRow("empty:", "zero-byte files only")
            syntaxRow("note", "a plain word containing “/” is matched against the full path, "
                        + "exactly like Everything")
        }
    }

    private func syntaxRow(_ code: String, _ description: String) -> some View {
        GridRow {
            Text(code)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.tint)
                .textSelection(.enabled)
            Text(description)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Flags

    private var flagsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            flagsRow("regex:^report\\d+", "treat the term as a regular expression")
            flagsRow("case:MyFile", "case-sensitive matching (default: insensitive)")
            flagsRow("wholeword:report", "match whole words only")
            flagsRow("wildcards:false", "force wildcards off (on by default when * or ? appear)")
            flagsRow("note", "all flags accept :true / :false and combine freely with the syntax above")
        }
    }

    private func flagsRow(_ code: String, _ description: String) -> some View {
        GridRow {
            Text(code)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.tint)
                .textSelection(.enabled)
            Text(description)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Views & sorting

    private var viewsText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Use the segmented picker in the toolbar (or View menu) to switch views. "
                 + "Your choice is remembered between launches.")
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                viewRow("Details", "columns you can sort; toggle columns from View ▸ Columns")
                viewRow("List", "names with size and modified date, one per row")
                viewRow("Small Icons", "compact icon grid")
                viewRow("Large Icons", "roomy icon grid — file type is obvious at a glance")
            }
        }
    }

    private func viewRow(_ name: String, _ description: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.tint)
            Text(description).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private var sortingText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("In Details view, click a column header to sort by that property; click it "
                 + "again to reverse the order (ascending ⇄ descending). The sort order is kept "
                 + "across searches and view changes.")
                .foregroundStyle(.secondary)
            Text("Columns can be shown or hidden from View ▸ Columns (Name, Parent Path, Path, "
                 + "Extension, Size, Modified, Created).")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Shortcuts

    private var shortcutsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            shortcutRow("Enter / double-click", "open the selected item")
            shortcutRow("Right-click (or ⌃-click)", "context menu — Open, Reveal in Finder, Copy Path, Copy Name")
            shortcutRow("Menu-bar icon", "left-click toggles the search window; right-click opens its menu")
            shortcutRow("⇧⌘O", "Add Folders to Index…")
            shortcutRow("⇧⌘K", "Rebuild Index")
            shortcutRow("⌘,", "Settings")
            shortcutRow("⌘?", "This help window")
        }
    }

    private func shortcutRow(_ keys: String, _ action: String) -> some View {
        GridRow {
            Text(keys)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.tint)
            Text(action).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: - About

    private var aboutText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mine is an independent implementation of the Everything® concept by voidtools — "
                 + "not a copy, port, or fork.")
                .foregroundStyle(.secondary)
            Text("Index store: ~/Library/Application Support/Mine/index.dat · "
                 + "Excludes: ~/Library/Application Support/Mine/excludes.txt")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
        }
    }
}