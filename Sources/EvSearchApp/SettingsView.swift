import SwiftUI
import EvSearchCore
import AppKit

/// Settings window (⌘,) — manages registered top-level index roots,
/// the live watcher, and index storage. Everything's Tools ▸ Options
/// analogue, restricted to top-level directory registration.
struct SettingsView: View {
    @EnvironmentObject private var model: SearchModel
    @State private var launchAtLoginOn: Bool = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?

    var body: some View {
        TabView {
            rootsTab
                .tabItem { Label("Index Roots", systemImage: "folder.badge.plus") }
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 420)
        .onAppear { launchAtLoginOn = LaunchAtLogin.isEnabled }
    }

    // MARK: - Roots tab

    private var rootsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("등록된 최상위 디렉토리 (인덱스 루트)")
                .font(.headline)
            if model.roots.isEmpty {
                Text("등록된 루트가 없습니다. 'Add Folder…'로 검색할 최상위 디렉토리를 추가하세요.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                List {
                    ForEach(model.roots, id: \.self) { root in
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.tint)
                            Text(root)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                model.removeRoot(root)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("이 루트와 인덱스에서 제거")
                        }
                    }
                }
            }
            HStack {
                Button("Add Folder…") {
                    model.chooseFoldersToAdd()
                }
                Button("Reindex All Roots") {
                    model.rebuildIndex()
                }
                .disabled(model.roots.isEmpty || model.isScanning)
                Spacer()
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
            Text("최상위 디렉토리만 등록할 수 있습니다: 이미 등록된 루트의 하위 폴더는 거부되고, 상위 폴더를 추가하면 하위 루트는 자동으로 통합됩니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    // MARK: - General tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("macOS 시작 시 자동 실행 (로그인 항목)", isOn: $launchAtLoginOn)
                .onChange(of: launchAtLoginOn) { _, newValue in
                    do {
                        try LaunchAtLogin.setEnabled(newValue)
                        launchAtLoginError = nil
                    } catch {
                        // Revert the toggle to the real system state on failure.
                        launchAtLoginOn = LaunchAtLogin.isEnabled
                        launchAtLoginError = "로그인 항목 변경 실패: \(error.localizedDescription)"
                    }
                }
            if let launchAtLoginError {
                Text(launchAtLoginError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("로그인 시 Mine이 자동으로 시작됩니다. Everything의 \"Everything on startup\"와 동일한 역할입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Toggle("파일 변경 실시간 감시 (FSEvents)", isOn: $model.watchEnabled)
            Text("등록된 루트만 감시합니다. Everything의 USN 저널 모니터링과 동일한 역할입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            GroupBox("저장소") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("인덱스 저장소", value: IndexStore.defaultURL.path)
                    LabeledContent("루트 저장소", value: IndexRoots.storeURL.path)
                    LabeledContent("제외 목록", value: "~/Library/Application Support/Mine/excludes.txt")
                    Button("Finder에서 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([IndexStore.defaultURL])
                    }
                }
                .padding(8)
            }
            Spacer()
        }
        .padding(16)
    }
}