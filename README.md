# Mine — Everything-style instant file search for macOS

Mine is an instant file search tool for macOS that natively reimplements the concept
behind Windows' [Everything](https://www.voidtools.com) (by voidtools). Its core logic
was studied by statically analyzing `everything.exe` 1.4.1.1032 with REA (Ghidra 12.2),
after which it was reimplemented from scratch in Swift by mirroring the original's
architecture. This is an independent implementation — not a copy, port, or fork of the
original code.

## Everything → Mine architecture mapping

| Everything (Windows) | Evidence (REA analysis) | Mine (macOS) |
|---|---|---|
| NTFS USN journal real-time monitoring | `DeviceIoControl` + `FSCTL_READ_USN_JOURNAL`, `_db_monitor_ntfs_process_usn_records_thread_proc` strings/imports | **FSEvents API** (`FSEventStreamCreate`, directory event → rescan-diff) |
| `FindFirstFileW`/`FindNextFileW` full scan | KERNEL32 imports confirmed | `FileManager.contentsOfDirectory` BFS + APFS dual-volume handling (`/` ↔ `/System/Volumes/Data`) |
| In-memory DB (`Everything.db`) | `CreateMutexW` single-instance, DB-save strings | `FileIndex` (thread-safe array + hash) + `IndexStore` (binary snapshot) |
| `search_as_you_type` | settings strings confirmed | 120 ms-debounced live search (`Task.detached`) |
| `fast_ascii_search` | settings strings confirmed | Precomputed lowercase string matching |
| Search functions `file:` `folder:` `ext:` `size:` `dm:` `dc:` `parent:` `child:` `path:` | Exhaustive string confirmation | Same syntax implemented (`SearchQuery`) |
| Flags `regex:` `case:` `wholeword:` `wildcards:` | Strings confirmed | Same implementation (glob/regex matchers) |
| Win32 list-view GUI | USER32/GDI32/COMCTL32 imports | **SwiftUI** `Table` + onboarding + status bar |
| Named-pipe IPC (`CreateNamedPipeW`) | Import confirmed | Excluded in v1 (replaced by the CLI) |
| HTTP server (Winsock) | `WS2_32` imports confirmed | Excluded in v1 |

## Build

From the repository root:

```bash
# The Command Line Tools toolchain lacks the SwiftUI macro plugin, so the Xcode
# toolchain must be specified:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release

# Create the .app bundle (recommended — without a bundle it won't register with WindowServer):
./scripts/make-app.sh
open .build/macos-app/Mine.app
```

Tests:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test   # 34 tests
```

## Usage

### GUI (Mine.app)
- **Menu-bar resident**: closing the windows keeps the magnifying-glass icon in the clock
  area (just like Everything's tray icon).
  - **Left click**: toggle the search window open/hidden
  - **Right click** (or ⌃-click): dropdown menu — index status, toggle window, add folder,
    reindex, toggle watch, help, settings (⌘,), quit
- Results appear as you type in the search box (search-as-you-type, same as Everything)
- Double-click / Enter: open · Right-click: reveal in Finder, copy path/name
- **View modes** (toolbar picker or View menu, Everything's view menu analogue):
  Details (sortable columns), List, Small Icons, Large Icons — the choice is persisted
- **Sorting**: click a column header in Details view to sort by that property; click
  again to reverse. Columns can be toggled from View ▸ Columns
  (Name, Parent Path, Path, Extension, Size, Modified, Created)
- Menu: **File ▸ Add Folders to Index…** (⇧⌘O), **Rebuild Index** (⇧⌘K), **Watch for Changes** toggle
- **Help**: Help menu ▸ Mine Help (⌘?) — in-app reference for search syntax, view modes,
  sorting and shortcuts (also in the menu-bar dropdown)
- The `Watch` checkbox in the status bar turns FSEvents live monitoring on/off
- Index store: `~/Library/Application Support/Mine/index.dat` (auto-saved on quit, auto-loaded on start)
- Excludes list: `~/Library/Application Support/Mine/excludes.txt` (one per line; treated as a
  path prefix when it contains `/`)

### CLI (evsearch)
```bash
evsearch volumes                 # list detected volumes
evsearch index [paths...]        # full scan, then save (omit for a light scan = all volumes)
evsearch search <query...>       # search the saved index
evsearch watch [--interval N]    # FSEvents daemon + auto-save every N seconds
evsearch stats                   # index statistics
```

### Search syntax (Everything 1.4 syntax)

Operators: space = AND, `|` = OR (binds tighter than AND, Everything's default), `!` = NOT,
`< >` = grouping, `"…"` = exact phrase, `*` `?` = wildcards (whole name). A word containing `/` is matched against the full path.

| Kind | Syntax |
|---|---|
| Modifiers (`mod:text` → that text; bare `mod:` → every later word; `no` prefix disables) | `case:` `ww:`/`wholeword:` `wfn:`/`wholefilename:`/`exact:` `startwith:` `endwith:` `path:` `regex:` `wildcards:` `diacritics:` `file:` `folder:` (`ascii:`/`utf8:` accepted) |
| Type macros (Everything's extension lists) | `pic:` `video:` `audio:` `doc:` `zip:` `exe:` |
| Literal macros | `quot:` `apos:` `amp:` `lt:` `gt:` `#<n>:` `#x<n>:` |
| Extension | `ext:jpg;png` |
| Size | `size:>1mb`, `size:1mb..5mb`, `size:tiny/small/medium/large/huge/gigantic/empty/unknown` |
| Dates | `dm:` `dc:` `da:` (and `datemodified:` …): `today`, `yesterday`, `thisweek`, `prevmonth`, `last3days`, month/weekday names, `2024`, `2024-06`, `20240601`, `2024-06-01T10:30`, ranges `a..b`, `unknown` |
| Folders | `parent:`/`infolder:` (direct, no subfolders), `shell:downloads`, `child:`, `childcount:`, `childfilecount:`, `childfoldercount:`, `empty:` (empty folders), `depth:`/`parents:`, `root:` |
| Names | `len:`, `filelist:a\|b`, `type:` (Finder kind) |
| Contents | `content:` `utf8content:` `ansicontent:` `utf16content:` `utf16becontent:` — read at query time; cloud-only placeholders are skipped |
| Duplicates (grouped) | `sizedupe:` `dupe:` `namepartdupe:` `dmdupe:` `dcdupe:` `dadupe:` |
| Result limit | `count:100` |

Not supported (they need data Mine does not index, and give an error instead of 0 results):
`attrib:`, `dr:`/`daterun:`, `rc:`/`recentchange:`, `runcount:`, media/image metadata
(`album:` `artist:` `title:` `width:` `height:` `dimensions:` …), and the NTFS-only `frn:` `fsi:`.

## macOS-specific handling

- **APFS dual volumes**: `/` (system) and `/System/Volumes/Data` (user data) are separate
  volumes. When scanning `/`, the `/System/Volumes*` subtrees are excluded to avoid duplicate
  indexing, and the data volume is scanned as a separate root.
- **FSEvents directory-level events**: unlike USN (per-file), FSEvents reports directory-level
  events (of the form `docs/`, with a trailing slash). The applier rescan-diffs that directory
  to upsert new files / remove deleted ones (0.4 s debounce).
- **TCC**: accessing Desktop/Documents/Downloads triggers a macOS permission prompt. For full
  search, Mine (or Terminal) must be allowed under System Settings ▸ Privacy and Security ▸
  Full Disk Access.
- **No symlink tracking**: to prevent loops/duplicates, only the link itself is indexed (same
  policy as Everything).

## Limitations (v1) / future work

- `content:` reads files at query time and skips cloud-only (dataless) placeholders, so it does not download them
- HTTP server / IPC are not supported — replaced by the CLI
- `da:` (accessed date) is substituted with the modified date, since macOS has no access-time API
- The index snapshot is saved on quit/manual action — on a crash, up to `interval` worth of
  changes can be lost
- A global shortcut (the toggle hotkey equivalent to Everything's Win+E) is not supported —
  it would require Accessibility permission

## Analysis artifacts (local only — not included in the repository)

This project is based on the following local analysis artifacts, but the proprietary binary and
extracted strings carry no redistribution rights, so they are not included in the repository
(excluded via `.gitignore`).

- REA session Evidence: `everything.exe` SHA-256 `f191f756...512e36`
- String extraction: `analysis/extracted/strings_utf16.txt` (65,615 entries), `strings_ascii.txt` (11,828 entries)
- Ghidra test project: `~/ghidra/test/project` (for disassembly verification)