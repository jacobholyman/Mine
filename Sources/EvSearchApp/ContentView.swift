import SwiftUI
import EvSearchCore
import AppKit

struct ContentView: View {
    @EnvironmentObject private var model: SearchModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var selectedRecordIDs: Set<FileRecord.ID> = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if model.roots.isEmpty {
                OnboardingView()
            } else {
                resultsTable
            }
            Divider()
            statusBar
        }
        .onAppear {
            searchFocused = true
            // Let the menu-bar status item re-open this window and Settings.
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

    // MARK: - Results table

    private var resultsTable: some View {
        Table(model.results, selection: $selectedRecordIDs) {
            TableColumn("Name") { record in
                HStack(spacing: 5) {
                    Image(systemName: record.isDirectory ? "folder.fill" : "doc.fill")
                        .foregroundStyle(record.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .imageScale(.small)
                    Text(highlighted(record.name, query: model.queryText))
                        .textSelection(.enabled)
                }
            }
            .width(min: 180, ideal: 260)
            TableColumn("Parent Path") { record in
                Text(record.parentPath)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .width(min: 160, ideal: 240)
            TableColumn("Size") { record in
                Text(record.sizeString)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Modified") { record in
                if let d = record.modifiedDate {
                    Text(d, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .width(min: 110, ideal: 140)
        }
        .contextMenu(forSelectionType: FileRecord.ID.self) { ids in
            let selected = model.results.filter { ids.contains($0.id) }
            Button("Open") {
                if let first = selected.first { model.open(first) }
            }
            .disabled(selected.isEmpty)
            Button("Reveal in Finder") {
                if let first = selected.first { model.revealInFinder(first) }
            }
            .disabled(selected.isEmpty)
            Divider()
            Button("Copy Path") {
                if let first = selected.first { model.copyPath(first) }
            }
            .disabled(selected.isEmpty)
            Button("Copy Name") {
                if let first = selected.first { model.copyName(first) }
            }
            .disabled(selected.isEmpty)
        } primaryAction: { ids in
            if let id = ids.first,
               let record = model.results.first(where: { $0.id == id }) {
                model.open(record)
            }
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

    // MARK: - Highlighting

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
}

// FileRecord needs Identifiable for Table selection
extension FileRecord: Identifiable {
    public var id: String { path }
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

