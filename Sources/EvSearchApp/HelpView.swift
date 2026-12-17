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
            group("Operators")
            syntaxRow("report 2024", "space = AND: every word must match")
            syntaxRow("jpg|png", "| = OR (binds tighter than AND: a b|c = a AND (b OR c))")
            syntaxRow("!temp", "! = NOT")
            syntaxRow("<pic:|video:> dm:2024", "< > = grouping")
            syntaxRow("\"quarterly report\"", "an exact phrase (double quotes)")
            syntaxRow("*.pdf  report?.doc", "wildcards: * (any run) and ? (one character), whole name")
            syntaxRow("etc/hosts", "a word containing / is matched against the full path")

            group("Modifiers — mod:text applies to that text; a bare mod: to every later word")
            syntaxRow("case:PSCAD", "match case (nocase: turns it off)")
            syntaxRow("ww:report", "whole words only (wholeword:)")
            syntaxRow("wfn:cat.jpg", "the whole file name (wholefilename:, exact:)")
            syntaxRow("startwith:IMG_  endwith:.png", "name starts / ends with the text")
            syntaxRow("path:pics", "match against the full path instead of the name")
            syntaxRow("regex:^\\d{8}\\.jpg$", "regular expression")
            syntaxRow("nowildcards:a*b", "treat * and ? literally")
            syntaxRow("nodiacritics:cafe", "ignore accents (é = e)")
            syntaxRow("file:  folder:", "files only / folders only (file:report = files named report)")

            group("Macros")
            syntaxRow("pic: video: audio: doc: zip: exe:", "file-type groups (Everything's extension lists)")
            syntaxRow("quot: apos: amp: lt: gt: #38: #x26:", "literal \" ' & < > and characters by code")

            group("Functions — value can be =, <, <=, >, >=, a..b or a-b")
            syntaxRow("ext:jpg;png", "by extension (; or , separated)")
            syntaxRow("size:>1mb  size:1mb..5mb", "file size; units kb mb gb tb")
            syntaxRow("size:tiny small medium large huge gigantic empty", "10KB / 100KB / 1MB / 16MB / 128MB bands, 0 bytes")
            syntaxRow("dm:today  dc:2024  da:lastweek", "modified / created / accessed date")
            syntaxRow("dm:thisyear prevmonth last3days 2024-06 20240601", "date words and formats; dm:unknown = no date")
            syntaxRow("parent:~/Downloads  infolder:", "directly in that folder (no subfolders); parent:Name = folder name")
            syntaxRow("shell:downloads", "inside a known folder, subfolders included")
            syntaxRow("child:*.mp3", "folders that directly contain a matching item")
            syntaxRow("childcount:  childfilecount:  childfoldercount:", "folders by number of items")
            syntaxRow("empty:", "empty folders")
            syntaxRow("depth:3  root:", "number of parent folders / top of an indexed folder")
            syntaxRow("len:<5", "file-name length")
            syntaxRow("type:PDF", "kind as shown by Finder (e.g. PDF document, Folder)")
            syntaxRow("filelist:a.txt|b.txt", "any of these exact names")
            syntaxRow("content:hello", "file contents (slow; cloud-only files are skipped)")
            syntaxRow("sizedupe:  dupe:  namepartdupe:  dmdupe:", "duplicates by size / name / name without ext / date, grouped")
            syntaxRow("count:100", "show at most this many results")
        }
    }

    private func group(_ title: String) -> some View {
        GridRow {
            Text(title).font(.subheadline.bold()).gridCellColumns(2).padding(.top, 6)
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