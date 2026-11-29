# 휙 / Hwik — 설계

맥 런처. Raycast의 무료 핵심 기능(클립보드·스니펫·창 관리)에 Alfred의 장점(워크플로, 파일 작업, 가벼움)을 더한다.
계정·클라우드·AI는 넣지 않는다. 한국어 사용자에게 Raycast보다 나은 점을 하나씩 확실히 만든다.

- 번들 ID `dev.papig.hwik`, 서명 팀 `GBN9T65259`
- Swift + AppKit(패널·결과 목록 NSTableView·단축키·접근성) + SwiftUI(설정 창), XcodeGen(`project.yml`이 소스)
- 대상 macOS 14+

## 1차 범위 (2026-11-29 사용자 선택)

| 기능 | 출처 | 휙에서 더 나은 점 |
|---|---|---|
| 앱 실행 + 계산기 | 둘 다 | 한글 초성 검색(`ㅋㅋㅇㅌ` → 카카오톡), 한글 이름·영어 이름 둘 다로 찾기, **한영 오타 검색**(`초개ㅡㄷ` → chrome) |
| 클립보드 기록 + 스니펫 | Raycast(무료) / Alfred(유료) | 비밀번호 관리자·숨김 표시(`ConcealedType`) 자동 제외가 기본값 |
| 창 관리 | Raycast | 반쪽·4분할·가운데·최대화, 전역 단축키 |
| 워크플로(스크립트 연결) | Alfred | **Alfred Script Filter JSON 호환** → 기존 Alfred 스크립트를 거의 그대로 사용 |
| 파일 검색·파일 작업 | Alfred | 열기 / Finder에서 보기 / 경로 복사 / 다른 앱으로 열기 / 이동 / 휴지통 / 미리보기(Quick Look) |
| 가볍게 | Alfred | 목표: 띄우는 시간 < 50ms, 상주 메모리 < 60MB, Node 런타임 없음 |

넣지 않는 것: AI, 계정·동기화, 확장 스토어, 받아쓰기.

## 구조

```
Hwik.app
├─ HotKey        전역 단축키(Carbon RegisterEventHotKey — 권한 불필요)
├─ Panel         NSPanel(nonactivating, floating) + NSTableView 목록. 포커스 뺏지 않고 뜸
├─ Query         입력 → 각 Provider에 병렬 질의 → 점수 합산 → 정렬
├─ Providers
│   ├─ Apps          /Applications·/System/Applications·~/Applications 색인 + FSEvents 갱신
│   ├─ Calculator    자체 수식 파서(NSExpression은 잘못된 입력에 죽어서 안 씀)
│   ├─ Clipboard     NSPasteboard changeCount 감시 → SQLite
│   ├─ Snippets      키워드로 검색 → 붙여넣기, ~/.config/hwik/snippets.json (자동 확장은 2차)
│   ├─ Files         NSMetadataQuery(Spotlight 색인 재사용)
│   ├─ Windows       AXUIElement로 앞 창 위치·크기 변경
│   └─ Scripts       ~/.config/hwik/scripts 의 스크립트 실행
├─ Ranking       퍼지 매칭 + 초성 + 한영 오타 변환 + frecency(자주·최근)
└─ Store         SQLite(시스템 libsqlite3 직접 사용) — 클립보드 기록. 스니펫은 사람이 고칠 수 있게 JSON
```

### 한글 처리 (핵심 차별점)
- **초성**: 색인할 때 이름마다 초성 문자열을 미리 만들어 둔다(`카카오톡` → `ㅋㅋㅇㅌ`).
- **한영 오타**: 한글을 두벌식 키 문자열로 바꿔 같은 공간에서 비교한다. 입력 `초개ㅡㄷ` → `chrome`,
  한글 이름 카카오톡 → `zkzkdhxhr`(영어 상태로 친 입력과 일치), 조합 중 `카카오ㅌ` → `zkzkdhx`(앞부분 일치). 영→한 조합기가 필요 없다.
- **입력 소스 전환**: 설정으로 켜면 패널이 뜰 때 ABC로 바꾸고 닫을 때 원래대로 돌려놓는다(TISSelectInputSource).
  위의 오타 검색이 있으니 기본값은 끔.
- 앱 이름은 `CFBundleDisplayName`의 ko·en 지역화 이름을 둘 다 색인한다(예: "계산기"와 "Calculator").

### 클립보드
- 텍스트·이미지·파일 경로를 저장. 기본 보관 3개월 / 최대 1,000개(설정 가능).
- 제외 규칙: `org.nspasteboard.ConcealedType`·`TransientType`이 붙은 항목, 제외 앱 목록(1Password, 키체인 접근, Bitwarden 기본 포함).
- 붙여넣기: 선택한 항목을 클립보드에 넣고 앞 앱에 ⌘V를 보낸다(CGEvent, 손쉬운 사용 권한 필요).

### 워크플로 (스크립트)
- `~/.config/hwik/scripts/*.{sh,py,rb,js,...}` — 파일 첫머리 주석으로 메타데이터를 단다.
  ```sh
  #!/bin/bash
  # @hwik.title  사내 위키 검색
  # @hwik.keyword wiki
  # @hwik.mode   list        # list | silent | copy | paste | open
  ```
- `list` 모드는 표준출력으로 **Alfred Script Filter JSON**(`{"items":[{"title","subtitle","arg",...}]}`)을 받는다.
  `arg`를 Enter로 열기/복사/다음 스크립트에 넘기기.
- 입력이 바뀔 때마다 다시 실행(디바운스 150ms, 이전 실행은 취소).

### 권한
| 권한 | 쓰는 곳 | 없을 때 |
|---|---|---|
| 손쉬운 사용 | 창 관리, 붙여넣기(⌘V 보내기) | 창 관리 끔, 붙여넣기 대신 복사만 |
| 전체 디스크 접근 | 불필요(Spotlight 색인 사용) | — |
| 입력 모니터링 | 스니펫 자동 확장(2차) | 키워드 검색으로만 사용 |

**샌드박스 안 함**(쪽뷰와 다름): 다른 앱 창 조작·스크립트 실행·키 입력 보내기가 샌드박스에서 막힌다.
그래서 App Store가 아니라 **공증 DMG로만 배포**한다.

## 마일스톤

| | 내용 | 완료 기준 |
|---|---|---|
| M0 ✅ | XcodeGen 뼈대, 메뉴바 아이콘, 전역 단축키로 빈 패널 띄우기/닫기(Esc·포커스 잃으면 닫힘), 단축키 프리셋 메뉴 | 단축키 → 50ms 안에 뜸 (실측 첫 45~57ms, 이후 11~14ms) |
| M1 ✅ | 앱 색인 + 퍼지·초성·한영 오타 검색 + frecency + 계산기 | `ㅋㅋㅇㅌ`, `초개ㅡㄷ`, `zkzkdhxhr`, `카카오ㅌ`, `2*(3+4)` 동작, 테스트 24개 |
| M2 ✅ | 클립보드 기록(감시·저장·제외 규칙·검색·붙여넣기) + 빈 입력 제안 4개 | 숨김 표시·제외 앱 복사가 기록 안 남음(테스트), 테스트 40개 |
| M3 ✅ | 창 관리(명령 + 전역 단축키) + 클립보드 고정 | 반쪽(1/2→2/3→1/3)·4분할·가운데·최대화·화면 이동·원래대로, 실제 창 이동 확인, 테스트 51개 |
| M4 ✅ | 파일 검색 + 파일 작업(⌘K 동작 목록) + Quick Look + 앱 아이콘(별똥별) | 한글 파일명·다운로드 폴더 검색, 이동·휴지통, 테스트 60개 |
| M5 ✅ | 스크립트 워크플로(메타데이터 주석, Script Filter JSON) + 하단 띠 + ⌘Space | k8s·k8sall 스크립트, 테스트 69개 |
| M6 ✅ | 스니펫(저장·검색·붙여넣기·원래 클립보드 복구, `{date}`·`{clipboard}`·`{cursor}` 등 치환, 스니펫 모드 미리보기, 클립→스니펫 ⌘S), 설정 창(일반·스니펫·창 관리·스크립트, 단축키 녹화, 클립보드 보관 설정), 로그인 시 실행·설치, 디자인 1차 | 테스트 88개 |
| 언어 ✅ | 한국어·영어 전환(설정 → 일반, 시스템 따르기), 언어팩 JSON(`~/.config/hwik/lang`, 템플릿 내보내기, 빠진 키는 영어로), 검색은 모든 언어 이름으로 | 테스트 100개 |
| 2차 | 스니펫 자동 확장, 단위·환율 변환, 번역·웹 검색 단축어 | — |

## 정할 것
- 단축키: 기본 **⌥Space**. 사용자는 ⌘Space 사용 중(2026-11-29). 설정 창에서 아무 조합이나 녹화 가능.
- UI 언어: 한국어·영어(2026-11-29). xcstrings 대신 자체 JSON 언어팩 — 사용자가 앱을 다시 빌드하지 않고 언어를 더할 수 있게.
- 공개 여부·라이선스: 쪽뷰처럼 GitHub 공개(MIT) + 공증 DMG를 기본안으로.
