import SwiftUI
import EvSearchCore
import AppKit

struct ContentView: View {
    @EnvironmentObject private var model: SearchModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var selectedRecordIDs: Set<FileRecord.ID> = []
    /// Sort state for Details view — clicking a column header updates this
    /// (Everything sorts its list view the same way).
    @State private var sortOrder: [KeyPathComparator<FileRecord>] = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if model.roots.isEmpty {
                OnboardingView()
            } else {
                resultsArea
            }
            Divider()
            statusBar
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("View", selection: $model.viewMode) {
                    ForEach(MineViewMode.allCases) { mode in
                        Image(systemName: mode.symbol)
                            .help(mode.helpText)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }
        }
        .onAppear {
            searchFocused = true
            // Let the menu-bar status item re-open this window, Settings and Help.
            MainWindowController.openWindowAction = openWindow
            MainWindowController.openSettingsAction = openSettings
        }
    }

    // MARK: - Search bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search files… (try: *.pdf, regex:^report, ext:jpg,png, size:>1mb)", text: $model.queryText)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($searchFocused)
                .onChange(of: model.queryText) { _, _ in
                    model.queryChanged()
                }
            if !model.queryText.isEmpty {
                Button {
                    model.queryText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if model.isScanning {
                ProgressView()
                    .controlSize(.small)
                Text(model.scanProgress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Results area (view-mode switch)

    @ViewBuilder
    private var resultsArea: some View {
        switch model.viewMode {
        case .details:    detailsTable
        case .list:       listView
        case .smallIcons: iconGrid(iconSize: 32)
        case .largeIcons: iconGrid(iconSize: 64)
        }
    }

    /// Results in the user's current sort order. Table also receives the
    /// sortOrder binding (header clicks + indicator arrows); sorting here as
    /// well keeps every view mode consistent and guarantees the order even
    /// if the table did not re-sort internally.
    private var sortedResults: [FileRecord] {
        guard !sortOrder.isEmpty else { return model.results }
        return model.results.sorted { a, b in
            for comparator in sortOrder {
                let result = comparator.compare(a, b)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return false
        }
    }

    // MARK: - Details view (sortable table)

    private var detailsTable: some View {
        Table(sortedResults, selection: $selectedRecordIDs, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { record in
                HStack(spacing: 5) {
                    Image(systemName: record.isDirectory ? "folder.fill" : "doc.fill")
                        .foregroundStyle(record.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .imageScale(.small)
                    Text(highlighted(record.name, query: model.queryText))
                        .textSelection(.enabled)
                }
            }
            .width(min: 180, ideal: 260)
            if model.visibleColumns.contains(.parentPath) {
                TableColumn("Parent Path", value: \.parentPath) { record in
                    Text(record.parentPath)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .width(min: 160, ideal: 240)
            }
            if model.visibleColumns.contains(.path) {
                TableColumn("Path", value: \.path) { record in
                    Text(record.path)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .width(min: 200, ideal: 300)
            }
            if model.visibleColumns.contains(.fileExtension) {
                TableColumn("Extension", value: \.fileExtension) { record in
                    Text(record.fileExtension.isEmpty ? "—" : record.fileExtension)
                        .foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 80)
            }
            if model.visibleColumns.contains(.size) {
                TableColumn("Size", value: \.size) { record in
                    Text(record.sizeString)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 90)
            }
            if model.visibleColumns.contains(.modified) {
                TableColumn("Modified", value: \.modifiedSortKey) { record in
                    if let d = record.modifiedDate {
                        Text(d, format: .dateTime.year().month().day().hour().minute())
                    } else {
                        Text("—")
                    }
                }
                .width(min: 110, ideal: 140)
            }
            if model.visibleColumns.contains(.created) {
                TableColumn("Created", value: \.createdSortKey) { record in
                    if let d = record.createdDate {
                        Text(d, format: .dateTime.year().month().day().hour().minute())
                    } else {
                        Text("—")
                    }
                }
                .width(min: 110, ideal: 140)
            }
        }
        .contextMenu(forSelectionType: FileRecord.ID.self) { ids in
            ResultContextMenu(ids: ids, records: model.results)
        } primaryAction: { ids in
            if let id = ids.first,
               let record = model.results.first(where: { $0.id == id }) {
                model.open(record)
            }
        }
    }

    // MARK: - List view

    private var listView: some View {
        List(selection: $selectedRecordIDs) {
            ForEach(sortedResults) { record in
                HStack(spacing: 8) {
                    Image(nsImage: FileIconCache.shared.icon(for: record.path))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(highlighted(record.name, query: model.queryText))
                        .textSelection(.enabled)
                    Spacer()
                    Text(record.isDirectory ? "<DIR>" : record.sizeString)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let d = record.modifiedDate {
                        Text(d, format: .dateTime.month().day().year())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onTapGesture(count: 2) {
                    model.open(record)
                }
            }
        }
        .contextMenu(forSelectionType: FileRecord.ID.self) { ids in
            ResultContextMenu(ids: ids, records: model.results)
        }
    }

    // MARK: - Icon views

    private func iconGrid(iconSize: CGFloat) -> some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: iconSize + 56), spacing: 10)],
                spacing: 10
            ) {
                ForEach(sortedResults) { record in
                    IconCell(
                        record: record,
                        iconSize: iconSize,
                        isSelected: selectedRecordIDs.contains(record.id),
                        query: model.queryText,
                        onSelect: { selectedRecordIDs = [record.id] },
                        onOpen: { model.open(record) }
                    )
                }
            }
            .padding(12)
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack {
            if let err = model.lastIndexError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            } else if !model.queryText.isEmpty {
                Text("\(model.totalMatched) match(es) in \(String(format: "%.0f", model.searchMillis)) ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Text("\(model.indexStats.total) indexed")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Watch", isOn: $model.watchEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

// FileRecord needs Identifiable for Table selection
extension FileRecord: Identifiable {
    public var id: String { path }
}

// Sortable-table columns require non-optional Comparable values (Optional does
// not conform to Comparable), so dates get wrapper sort keys. Records without
// a date sort as oldest — Everything treats missing dates the same way.
extension FileRecord {
    var modifiedSortKey: Date { modifiedDate ?? Date.distantPast }
    var createdSortKey: Date { createdDate ?? Date.distantPast }
}

// MARK: - Shared pieces

/// Context menu shared by Details and List views (Everything's result menu).
private struct ResultContextMenu: View {
    let ids: Set<FileRecord.ID>
    let records: [FileRecord]

    var body: some View {
        let selected = records.filter { ids.contains($0.id) }
        Button("Open") {
            if let first = selected.first { SearchModel.shared?.open(first) }
        }
        .disabled(selected.isEmpty)
        Button("Reveal in Finder") {
            if let first = selected.first { SearchModel.shared?.revealInFinder(first) }
        }
        .disabled(selected.isEmpty)
        Divider()
        Button("Copy Path") {
            if let first = selected.first { SearchModel.shared?.copyPath(first) }
        }
        .disabled(selected.isEmpty)
        Button("Copy Name") {
            if let first = selected.first { SearchModel.shared?.copyName(first) }
        }
        .disabled(selected.isEmpty)
    }
}

/// One cell of the icon grid views.
private struct IconCell: View {
    let record: FileRecord
    let iconSize: CGFloat
    let isSelected: Bool
    let query: String
    let onSelect: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: FileIconCache.shared.icon(for: record.path))
                .resizable()
                .frame(width: iconSize, height: iconSize)
            Text(highlighted(record.name, query: query))
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 6).fill(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .simultaneousGesture(TapGesture(count: 1).onEnded { onSelect() })
        .contextMenu {
            Button("Open") { onOpen() }
            Button("Reveal in Finder") { SearchModel.shared?.revealInFinder(record) }
            Divider()
            Button("Copy Path") { SearchModel.shared?.copyPath(record) }
            Button("Copy Name") { SearchModel.shared?.copyName(record) }
        }
    }
}

/// Bold the first matched term range inside a name (Everything highlights matches).
private func highlighted(_ text: String, query: String) -> AttributedString {
    var attributed = AttributedString(text)
    let terms = SearchQuery.tokenize(query)
    for term in terms {
        guard !term.isEmpty, !term.contains(":"), !term.contains("*"), !term.contains("?") else { continue }
        let range = text.range(of: term, options: .caseInsensitive)
        if let range = range {
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].font = .body.bold()
            }
        }
    }
    return attributed
}

struct OnboardingView: View {
    @EnvironmentObject private var model: SearchModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("Mine")
                .font(.title.bold())
            Text("macOS를 위한 즉시 파일 검색 — Everything® 개념의 네이티브 재구현.\n검색할 최상위 디렉토리를 등록하면 인덱싱 후 입력 즉시 결과가 표시됩니다.\n창을 닫아도 메뉴 막대에 아이콘이 남아 앱이 상주합니다.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Add Folder…") {
                    model.chooseFoldersToAdd()
                }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                Button("Settings (⌘,)") {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
                .controlSize(.large)
            }
            Text("Tip: Desktop/Documents/Downloads 접근 권한 요청이 뜰 수 있습니다.\n전체 검색은 시스템 설정 ▸Privacy & Security ▸Full Disk Access에서 허용하세요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}