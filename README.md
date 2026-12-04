# Mine — Everything-style instant file search for macOS

Windows의 [Everything](https://www.voidtools.com)(voidtools) 개념을 macOS 네이티브로 재구축한
즉시 파일 검색 도구. REA(Ghidra 12.2)로 `everything.exe` 1.4.1.1032를 정적 분석해
핵심 로직을 파악한 뒤, 아키텍처를 미러링해 Swift로 새로 구현한 것이다 (원본 코드 복제 아님).

## Everything → Mine 아키텍처 매핑

| Everything (Windows) | 증거 (REA 분석) | Mine (macOS) |
|---|---|---|
| NTFS USN 저널实时监控 | `DeviceIoControl` + `FSCTL_READ_USN_JOURNAL`, `_db_monitor_ntfs_process_usn_records_thread_proc` 문자열/임포트 | **FSEvents API** (`FSEventStreamCreate`, 디렉토리 이벤트 → rescan-diff) |
| `FindFirstFileW`/`FindNextFileW` 전체 스캔 | KERNEL32 임포트 확인 | `FileManager.contentsOfDirectory` BFS + APFS 이중 볼륨 처리(`/` ↔ `/System/Volumes/Data`) |
| 인메모리 DB (`Everything.db`) | `CreateMutexW` 단일 인스턴스, DB 저장 문자열 | `FileIndex`(스레드 세이프 배열+해시) + `IndexStore`(바이너리 스냅샷) |
| `search_as_you_type` | 설정 문자열 확인 | 120ms 디바운스 라이브 검색 (`Task.detached`) |
| `fast_ascii_search` | 설정 문자열 확인 | 사전 계산된 소문자 문자열 매칭 |
| 검색 함수 `file:` `folder:` `ext:` `size:` `dm:` `dc:` `parent:` `child:` `path:` | 문자열 전수 확인 | 동일 문법 구현 (`SearchQuery`) |
| 플래그 `regex:` `case:` `wholeword:` `wildcards:` | 문자열 확인 | 동일 구현 (glob/정규식 매처) |
| Win32 리스트 뷰 GUI | USER32/GDI32/COMCTL32 임포트 | **SwiftUI** `Table` + 온보딩 + 상태 표시줄 |
| 명명 파이프 IPC (`CreateNamedPipeW`) | 임포트 확인 | v1 제외 (CLI가 대체) |
| HTTP 서버 (Winsock) | `WS2_32` 임포트 확인 | v1 제외 |

## 빌드

```bash
cd everything-macos
# CLT 툴체인에는 SwiftUI 매크로 플러그인이 없으므로 Xcode 툴체인 지정이 필요:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release

# .app 번들 생성 (권장 — 번들 없으면 WindowServer 등록 안 됨):
./scripts/make-app.sh
open .build/macos-app/Mine.app
```

테스트:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test   # 34 tests
```

## 사용법

### GUI (Mine.app)
- **메뉴 막대 상주**: 창을 닫아도 시계 영역에 확대경 아이콘이 상주 (Everything의 트레이 아이콘 동일).
  - **왼쪽 클릭**: 검색 창 열기/숨기기 토글
  - **오른쪽 클릭** (또는 ⌃클릭): 드롭다운 메뉴 — 인덱스 현황, 창 토글, 폴더 추가, 재인덱싱, 감시 토글, 설정(⌘,), 종료
- 검색창에 입력하는 즉시 결과 표시 (Everything과 동일한 search-as-you-type)
- 더블클릭/Enter: 열기 · 우클릭: Finder에서 보기, 경로/이름 복사
- 메뉴: **File ▸ Add Folders to Index…**(⇧⌘O), **Rebuild Index**(⇧⌘K), **Watch for Changes** 토글
- 상태 표시줄의 `Watch` 체크로 FSEvents 실시간 감시 on/off
- 인덱스 저장소: `~/Library/Application Support/Mine/index.dat` (종료 시 자동 저장, 시작 시 자동 로드)
- 제외 목록: `~/Library/Application Support/Mine/excludes.txt` (줄당 하나, `/` 포함 시 경로 프리픽스)

### CLI (evsearch)
```bash
evsearch volumes                 # 감지된 볼륨 목록
evsearch index [경로...]         # 전체 스캔 후 저장 (경량 생략 = 전 볼륨)
evsearch search <쿼리...>        # 저장된 인덱스로 검색
evsearch watch [--interval N]    # FSEvents 데몬 + N초마다 자동 저장
evsearch stats                   # 인덱스 통계
```

### 검색 문법 (Everything 호환 부분집합)
| 문법 | 예 |
|---|---|
| 공백 구분 어구 (AND) | `report 2024` |
| 와일드카드 (자동 감지) | `*.pdf`, `report?.doc` |
| 인용구 | `"quarterly report"` |
| 대소문자 구분 | `case: REPORT` |
| 정규식 | `regex:^rep.*\.pdf$` |
| 전체 단어 | `wholeword: report` |
| 타입 필터 | `file:` / `folder:` |
| 확장자 | `ext:jpg,png` |
| 크기 | `size:>1mb`, `size:100kb-1mb`, `size:0` |
| 날짜(수정/생성/접근) | `dm:today`, `dc:last30`, `da:>2024-01-01` |
| 폴더 필터 | `parent:Downloads`, `child:Documents`, `path:/Applications` |
| 빈 파일 | `empty:` |
| 경로 포함 어구 | `etc/hosts` (어구에 `/` 있으면 전체 경로 매칭) |

## macOS 특화 처리

- **APFS 이중 볼륨**: `/`(시스템)과 `/System/Volumes/Data`(사용자 데이터)는 별개 볼륨.
  `/` 스캔 시 `/System/Volumes*` 하위를 제외해 중복 인덱싱 방지, 데이터 볼륨을 별도 루트로 스캔.
- **FSEvents 디렉토리 단위 이벤트**: USN(파일 단위)과 달리 FSEvents는 디렉토리 단위 이벤트
  (`docs/` 형태, 트레일링 슬래시)를 보고. applier가 해당 디렉토리를 rescan-diff하여
  새 파일 upsert / 삭제 파일 remove 처리 (0.4초 디바운스).
- **TCC**: Desktop/Documents/Downloads 접근은 macOS 권한 프롬프트가 뜸. 전체 검색은
  시스템 설정 ▸Privacy and Security ▸Full Disk Access에서 Mine(또는 터미널) 허용 필요.
- **심링크 미추적**: 루프/중복 방지 — 링크 자체만 인덱싱 (Everything과 동일 정책).

## 한계 (v1) / future work

- `content:` (파일 내용 검색) 미지원 — Everything은 선택적 인덱싱
- HTTP 서버 / IPC 미지원 — CLI로 대체
- `da:`(접근 날짜)는 macOS에 접근 시간 API가 없어 수정 날짜로 대체
- 인덱스 스냅샷은 종료/수동 시점 저장 — 크래시 시 최대 `interval`만큼 유실 가능
- 전역 단축키(Everything의 Win+E에 해당하는 토글 핫키) 미지원 — Accessibility 권한 필요

## 분석 산출물 (로컬 전용 — 저장소에 포함하지 않음)

본 프로젝트는 아래 로컬 분석 산출물을 근거로 하였으나, 독점 바이너리·추출물은
재배포 권리가 없어 저장소에는 포함하지 않는다 (`.gitignore`로 제외).

- REA 세션 Evidence: `everything.exe` SHA-256 `f191f756...512e36`
- 문자열 추출: `analysis/extracted/strings_utf16.txt` (65,615개), `strings_ascii.txt` (11,828개)
- Ghidra 테스트 프로젝트: `/Users/jacob/ghidra/test/project` (역어셈블 검증용)