# 휙 / Hwik (macOS 런처)

번들 ID `dev.papig.hwik`. 설계·마일스톤은 `DESIGN.md`. Raycast(무료 핵심 기능) + Alfred(워크플로·파일 작업·가벼움).

## 빌드
- **XcodeGen**: `project.yml`이 소스. 파일 추가/삭제 후 `xcodegen generate` 필수.
- 빌드: `xcodebuild -project Hwik.xcodeproj -scheme Hwik -derivedDataPath build/dd build` (테스트는 `test`)
- 실행: `open build/dd/Build/Products/Debug/Hwik.app` (메뉴 막대 별똥별 아이콘, Dock 아이콘 없음)
- **설치**: `./scripts/install.sh` → Release 빌드를 `/Applications/Hwik.app`으로 교체하고 실행.
- **배포**: `scripts/release.sh`(Developer ID 서명 → 앱 공증·스테이플 → DMG 서명·공증·스테이플, `ASC_KEY_PATH/ASC_KEY_ID/ASC_ISSUER` 환경 변수).
  `adhoc` 인자는 이 맥 확인용. GitHub 릴리스 태그는 `v<버전>`.
  `/Applications`에서 처음 실행되면 로그인 시 실행을 한 번 켠다(`LoginItem`, SMAppService.mainApp, 메뉴에서 끄고 켬).
  개발용 Debug 빌드를 띄우면 설치본과 단축키가 겹치니 시험 전 `pkill -x Hwik`, 끝나면 `open /Applications/Hwik.app`.
  같은 Apple Development 인증서로 서명돼 손쉬운 사용·폴더 권한이 설치본에도 그대로 유지됨(확인함).
- 로그: `/usr/bin/log show --last 1m --info --predicate 'subsystem == "dev.papig.hwik"' --style compact`
  (zsh에선 `log`가 셸 내장 명령이라 반드시 `/usr/bin/log`. `.debug`는 디스크에 안 남으니 확인할 로그는 `.info`)
- arm64 전용, macOS 14+. **샌드박스 없음**(창 조작·스크립트·키 보내기) → 공증 DMG 배포만.

## 구조
- `App/AppDelegate.swift` 진입점(@main, accessory 정책), 메뉴 막대 메뉴, 단축키 적용·실패 처리
- `HotKey/` Carbon `RegisterEventHotKey`(권한 불필요, `kEventHotKeyExclusive`로 충돌 감지). 키는 물리 키코드로 저장.
  기본 ⌥Space. 프리셋: ⌥Space / ⌘Space / ⌃Space / ⌥⌘Space(메뉴 막대 → 단축키). 저장은 UserDefaults `hotKey`(JSON).
  ⌘Space를 고르면 Spotlight 단축키(symbolichotkeys 64)가 켜져 있는지 보고 경고.
  **Carbon은 시스템 단축키 목록에 있는 조합이면 꺼져 있어도 독점 등록을 거부한다**(⌘Space → -9878 taken). 그래서 `.taken`이고
  `SystemShortcuts.isDisabledSystemShortcut`이면 공유(옵션 0)로 다시 등록.
- `Panel/` nonactivating `NSPanel` — 앞 앱의 활성 상태를 뺏지 않는다(M2 붙여넣기 대상 유지). 포커스 잃으면 닫힘,
  Esc는 입력 지우기 → 비었으면 닫기. 결과 목록은 `NSTableView`(첫 응답자 안 됨, 포커스는 늘 검색창).
  ↑↓ 선택, ↩ 실행, ⌘↩ Finder에서 보기, ⌘1~9 n번째 실행(물리 키코드). 시작 시 `warmUp()`으로 창을 투명하게 한 번 띄워 둔다.
  한글 조합 중 글자도 검색하려고 필드 편집기 문자열(`currentText`)을 쓰고 텍스트·선택 변경 알림을 모두 듣는다.
- `Search/` `Hangul`(초성, 두벌식 키 문자열) · `FuzzyMatcher`(정확>앞부분>단어 앞부분>부분>띄엄띄엄) ·
  `Query`/`ItemMatcher`(이름, 한글 상태 오타, 영어 상태 오타·조합 중 글자, 초성) · `Frecency`(usage.json, 입력별 선택 학습) ·
  `SearchEngine`(공급원 합치기·정렬, 빈 입력이면 `suggestions()` = 휙 사용 기록 순 → 모자라면 macOS kMDItemLastUsedDate 순,
  기본 4개(설정 → 일반에서 끄기·1~8개, `SuggestionPrefs` = UserDefaults `suggestionsShown`·`suggestionsCount`), 휙 자신 제외. 마지막 실행 시각은 패널 열 때 백그라운드로 갱신, 1분에 한 번)
  - **모두 보기**(2026-12-06): 제안 아래 "모두 보기 · 앱·명령 N개 더" 줄(`.showAll`). 그 줄에서 ↓·↩·한 번 클릭 → `browseAll` 펼침
    (앱 이름순 → 휙 명령(위험한 것은 끝) → 스크립트 → 스니펫, 창 관리 명령·위 제안·휙 자신 제외). 펼친 동안 ↑↓는 끝에서 안 넘어감,
    Esc는 접기(하단 왼쪽 "접기 esc", 접으면 그 줄을 선택), 무엇이든 입력(공백·`'` 포함)·모드 변경·다시 열기면 접힘.
    제안을 꺼 두면 줄은 없고 빈 화면에서 ↓로 바로 펼침. 접힌 상태는 `browseCount`(세기만). 제안 8개면 9줄까지 보임.
    한 번 클릭으로 펼친 직후 더블클릭 간격 안의 두 번째 클릭은 무시(펼쳐진 같은 자리 앱이 실행되던 문제). 색인 갱신(`refresh`)은 보던 줄 유지.
  - 위험한 시스템 명령(재시동·종료·로그아웃·휴지통 비우기)은 사용 기록이 있어도 제안에 안 뜬다(↩ 한 번 자리라서).
    빈 입력 첫 검색 시간은 넣기 전과 같음(Debug 10~16ms).
- `Providers/` `AppIndex`(앱 폴더 훑기, 이름: ko.lproj/InfoPlist.strings → InfoPlist.loctable → 파일 이름, 폴더 감시로 재색인,
  같은 번들 ID는 하나만) · `Calculator`(자체 파서, NSExpression 금지)

- `Clipboard/` `ClipboardMonitor`(changeCount 0.4초 폴링, 실행 전 내용은 기록 안 함, 파일>글자>이미지 순,
  `ConcealedType`·`TransientType` 등 표시와 비밀번호 관리자 앱 제외, 휙이 쓴 내용은 `dev.papig.hwik.internal` 표시로 건너뜀) ·
  `ClipStore`(SQLite `clips.sqlite` 0600 + `clips/<sha256>.png` 0700, 같은 내용은 해시로 합쳐 맨 위로, 1000개·90일) ·
  `Paster`(클립보드에 다시 쓰기 + 앞 앱에 ⌘V, 손쉬운 사용 권한 없으면 클립보드까지만 하고 안내) · `ClipResults`(결과 줄)
  - 패널 클립보드 모드: ↩ 붙여넣기, ⌘↩ 복사만, ⇧⌘P 고정/해제, ⌘⌫ 삭제(이 모드에서만 가로챔), Esc는 런처에서 들어왔으면 런처로.
  - 고정(`pinned_at`): 맨 위에 고정한 순서대로, 개수·기간 제한과 모두 지우기에서 빠짐. 예전 DB는 `migrate()`가 열 추가.
  - 들어가는 길: 런처에서 "클립보드 기록"(명령, `클립`·`clip`·`ㅋㄹㅂㄷ`) / 단축키 기본 ⌃⌘V(메뉴에서 ⌥⌘C·⇧⌘V·⌥⌘V·끄기) / 메뉴.
  - 메뉴: 기록 멈춤(UserDefaults `clipboardPaused`), 모두 지우기(확인창).
- `HotKey/HotKeyCenter`는 슬롯 여러 개(`Slot` 1 런처, 2 클립보드, 100+ 창 명령). 휙 단축키끼리 겹치면 `.taken`.
- `Windows/` `WindowAction`(13개, 기본 단축키 = Rectangle 기본값: ⌃⌥←→↑↓ 절반, ⌃⌥U I J K 1/4, ⌃⌥↩ 최대화, ⌃⌥C 가운데,
  ⌃⌥⌘←→ 화면 이동, ⌃⌥⌫ 원래대로. Rectangle의 `alternateDefaultShortcuts = 1`은 Spectacle 방식이 아니라 이 기본값이었다) · `WindowGeometry`(순수 계산: 절반은 다시 누르면 1/2→2/3→1/3,
  AX 좌표 ↔ Cocoa 좌표 `flip`) · `WindowManager`(앞 앱 포커스 창을 AX로, 크기→위치→크기, AXEnhancedUserInterface 잠시 끔).
  - **Rectangle 등 다른 창 관리 앱이 실행 중이면 창 단축키는 쉰다**(그 앱들은 단축키를 독점 등록하지 않아 겹침 검사에 안 잡히고,
    두 앱이 같은 키에 반응하면 순환이 꼬인다). 런처·메뉴의 창 명령은 계속 동작.
    감지는 `NSWorkspace.runningApplications` KVO + 같은 목록에서 검색. didLaunch/didTerminate 알림은 메뉴 막대 앱(Rectangle)엔
    안 오고, `runningApplications(withBundleIdentifier:)`는 갱신이 늦어 상태가 뒤집혔다(둘 다 실제로 겪음). 실측: 켜면 즉시 쉼, 끄면 ~3초 뒤 이어받음.
  - 창 이동 실측은 `swiftc`로 시험 창 하니스를 만들어 자기 창을 `kAXWindowsAttribute`로 옮긴다(사용자 창·포커스 안 건드림).

- `Files/` `FileSearch`(NSMetadataQuery, 홈 범위, 이름 LIKE[cd] 단어별 AND, 빈 입력 = 최근 7일 연 파일, 0.12초 모음,
  최대 600건) · `FileRanker`(숨김·빌드 산출물·~/Library·.app 제외, 이름 일치+최근 사용+얕은 경로) · `FileActions`/`FileOps`
  (열기·Finder·미리보기·다른 앱·이동(같은 이름이면 " 2")·경로 복사·파일 복사·휴지통) · `FileAccess`(보호 폴더 권한 확인)
  - 들어가는 길: 런처 `파일 검색` 명령, 또는 입력 앞에 `'`/`f `. 패널 모드는 스택(`pushMode`/`popMode`), Esc로 한 단계씩.
  - 키: ↩ 열기, ⌘↩ Finder, ⌘Y Quick Look(키 창은 휙에 둔 채 `orderFront`), ⇧⌘C 경로, ⌘⌫ 휴지통, ⌘K 동작 목록.
  - **1개짜리 AND 묶음 조건은 NSMetadataQuery가 예외로 거부 → 앱 종료**(검색 범위를 정한 질의에서만 검사됨). 조건 1개면 묶지 말 것. 테스트 있음.
  - **보호 폴더(데스크탑·문서·다운로드) 권한이 없으면 Spotlight 결과에서 그 파일이 알림 없이 빠진다.** 처음 파일 검색할 때
    폴더 목록을 읽어 macOS 허락 창을 띄우고(백그라운드), 없으면 결과 맨 위에 전체 디스크 접근 권한 안내 줄. 터미널에서 돌린
    하니스는 터미널 권한으로 보여서 앱과 결과가 달랐다(헷갈림 주의).
- `Scripts/` 사용자 스크립트(M5): `~/.config/hwik/scripts/*` 맨 위 주석 `@hwik.title/keyword/mode(silent|copy|paste|list)/
  argument(none|optional|required)/placeholder/icon/subtitle`. `ScriptStore`(폴더 감시·재읽기, 경로 비교는 실제 경로로 —
  /var ↔ /private/var 때문에 URL ==가 틀렸음) · `ScriptRunner`(실행 권한 있으면 #!, 없으면 /bin/sh, PATH에 ~/.local/bin·
  Homebrew + 로그인 셸 PATH, 출력은 끝까지 읽으며 기다림(64KB 파이프 막힘 방지), 기본 30초 제한) ·
  `ScriptFilterItem`(Alfred Script Filter JSON, ↩ = URL·경로면 열기, 아니면 복사).
  - 런처: 스크립트 이름·키워드로 검색, "키워드 인자"면 맨 위에 인자 넣은 실행 줄. 인자 필수면 인자 입력 모드, list면 입력마다 재실행.
  - 키워드를 정확히 치면 +1000(사용 기록 가산 최대 ~470보다 큼) → 키워드 스크립트가 맨 위. 파일 이름도 이름으로 검색되므로
    키워드와 겹치는 파일 이름(k8s.sh)은 피할 것.
  - `~/.config/hwik/scripts`의 실제 스크립트는 **자동 시험에서 실행하지 말 것**(창을 열거나 ssh를 시도할 수 있다).
- `Snippets/` (M6) `Snippet`·`SnippetExpander`(순수 함수: `{date}` `{time}` `{datetime}` `{weekday}` `{date:형식}` `{time:형식}`
  `{clipboard}` `{uuid}` `{cursor}`(첫 번째만, ←를 몇 번 보낼지 `cursorBack`), 모르는 `{…}`는 그대로 — 코드 조각 보호) ·
  `SnippetStore`(`~/.config/hwik/snippets.json`, 사람이 고칠 수 있는 JSON `{"version":1,"snippets":[{id,name,keyword,text}]}`,
  id·keyword·version 없어도 읽음, 망가진 파일은 덮어쓰지 않음, 파일 없으면 예시 2개(today·now)로 만듦, 패널 열 때 수정 시각 보고 다시 읽기,
  검색 항목 캐시) · `PasteboardSnapshot`.
  - 런처: 스니펫 이름·키워드·초성으로 검색(키워드 정확히 = +1000), 명령 "스니펫"(`스니펫`·`snippet`) → 스니펫 모드(목록 + 채운 모양 미리보기,
    커서 자리는 ▏). ↩ 붙여넣기, ⌘↩ 복사만, ⌘E 설정 창에서 편집, ⌘N(스니펫 모드) 새로, 클립보드 모드 ⌘S = 고른 글을 새 스니펫으로.
  - 붙여넣기: 원래 클립보드를 통째로 떠 두고 → 채운 글(휙 표시, 기록 안 남음) → ⌘V → `{cursor}`면 ← n번 → 0.8초 뒤 그 사이
    클립보드가 안 바뀌었으면 원래 내용 복구(휙 표시 붙여서 재기록 안 됨). 권한 없으면 클립보드에 남기고 안내.
- `Settings/` (M6) 설정 창 = `NSTabViewController`(.toolbar) + SwiftUI 탭 5개: 일반(언어, 로그인 시 실행, 런처·클립보드 단축키 녹화,
  제안 보이기·개수, 잠자기 방지, 하단 바로가기 — 높이 고정이라 넘치면 Form이 스크롤) /
  클립보드(기록 켜기·보관 개수·기간(UserDefaults `clipMaxCount`·`clipMaxAgeDays`, 줄이면 바로 prune)·모두 지우기) /
  스니펫(목록 + 편집기, 고칠 때마다 저장, 자리표시 버튼은 NSTextView 커서 자리에 넣음, 똑똑한 따옴표·자동 고침 끔, 키워드 겹침 경고) /
  창 관리(13개 단축키 녹화·끄기·기본값으로) / 스크립트(폴더·불러온 목록·예시).
  - `SettingsModel`은 AppDelegate가 `rebuildMenu()`마다 채운다(메뉴와 같은 원천, 단축키는 저장값 기준). 적용은 `SettingsActions`.
  - `HotKeyRecorder`: 녹화 중엔 `HotKeyCenter.suspendAll()`(안 그러면 누른 조합이 휙 명령으로 감), 끝나면 `resumeAll()` 뒤에 적용.
    ⌃⌥⌘ 중 하나 필수, esc 취소, ⌫ 끄기. 다른 앱/창으로 가면 녹화 취소(단축키가 풀린 채 남지 않게). 창 닫아도 resume.
  - Dock 없는 앱이라 창 띄울 때 `NSApp.activate`, 닫으면 `NSApp.deactivate()`(원래 앱으로). 탭 제목은 hosting controller `title`.
- `Localization/L10n.swift` (2026-11-29) 언어: 화면 글자는 전부 `L("키")`/`L("키", ["n": 3])`. 키와 글은 언어팩 JSON에만 있다.
  - 앱에 든 팩 `Hwik/Resources/Lang/lang-ko.json`·`lang-en.json`(번들 리소스, 같은 키·같은 `{자리표시}` — 테스트가 검사).
    사용자 팩 `~/.config/hwik/lang/<코드>.json`(같은 형식, `_`로 시작하는 파일은 무시). 앱에 든 코드(ko·en)로 넣으면 그 키만 덮어씀.
  - 빠진 키 → 영어 → 한국어 → 키 이름. `키#one` = n이 1일 때(영어 단수), 원문을 찾은 그 팩에서만 찾는다.
    `*.aliases` = 쉼표로 나눈 검색용 다른 이름, 창·내장 명령 검색 이름은 **모든 팩의 이름**(영어 UI에서 "창"으로도 찾음).
  - 선택: 설정 → 일반 → 언어(UserDefaults `language` = `system`|코드). 시스템이면 전역 AppleLanguages 중 팩이 있는 첫 언어, 없으면 영어.
    ko·en을 고르면 앱 칸 `AppleLanguages`도 둔다(글 칸 메뉴 등 macOS 글자, 다음 실행부터). Info.plist `CFBundleLocalizations` ko·en.
  - 바꾸면 `L10n.didChange` → AppDelegate가 메인 메뉴·메뉴 막대·스니펫 검색 캐시·런처를 다시 만들고, 설정 창은 `LocalizedRoot`가
    `revision`으로 통째로 다시 그림(탭 이름은 `relabelTabs`). `SearchEngine.commands`는 언어 코드별 캐시.
  - "폴더 열기"는 `_template.json`(영어 원문 전체, code xx)과 `_README.txt`를 쓴다. 설정 창을 열 때 팩 폴더를 다시 읽는다.
  - 스니펫 날짜 이름: 스니펫 글에 한글이 있으면 ko_KR, 아니면 휙 언어(`SnippetExpander.dateLocale`). 예시 스니펫은 처음 만들 때 언어로.
  - 이미지 클립 글("이미지 1200×800")은 기록할 때 언어로 저장, 보여 줄 땐 크기만 뽑아 지금 언어로. 스크립트엔 `HWIK_LANG` 환경 변수.
  - 단위 테스트는 사용자가 고른 언어와 상관없이 한국어로 돈다(L10n이 XCTest를 알아봄, 저장도 안 함).
  - 새 글자를 넣을 땐 두 팩에 같은 키를 넣을 것. `L10nPackTests`가 소스의 `L("…")`와 팩을 맞대 보고, 안 쓰는 키도 잡는다.
- `System/SystemCommand` 시스템 명령(2026-12-03): 잠자기·화면 끄기(`pmset sleepnow`/`displaysleepnow`), 화면 잠금(login.framework
  `SACLockScreenImmediate`를 dlsym, 없으면 화면 끄기), 화면 보호기(ScreenSaverEngine.app), 디스크 모두 꺼내기(/Volumes 아래 꺼낼 수 있는·외장·네트워크
  볼륨, `unmountAndEjectDevice`), 휴지통 비우기(휙이 먼저 묻고 Finder `empty trash`), 재시작·시스템 종료·로그아웃(loginwindow에 `aevtrrst`/`aevtrsdn`/`aevtlogo`
  = macOS 확인창). Apple 이벤트는 osascript 자식으로(메인 스레드 안 막음) — `Hwik.entitlements`의 `automation.apple-events` +
  `NSAppleEventsUsageDescription`(ko/en InfoPlist.strings) 필요, 거절하면 -1743 → 자동화 설정 안내 알림. 실행은 AppDelegate `runSystemCommand`.
  **재시작·종료·로그아웃·휴지통 비우기·잠자기·잠금은 자동 시험에서 실행 금지**(사람이 확인).
- `Power/KeepAwake` 잠자기 방지(2026-11-29): IOPMAssertion 직접(프로세스 없음). 기본 PreventUserIdleSystemSleep(`caffeinate -i`,
  화면은 꺼짐), 설정 "화면도 켜 두기"면 PreventUserIdleDisplaySleep(`-d`, UserDefaults `keepAwakeDisplay`). 런처 명령 ↩ = 켜기/끄기(끌 때까지),
  메뉴 막대 하위 메뉴에 30분·1시간·2시간. 켜져 있으면 메뉴 막대 아이콘 오른쪽 아래에 점. "끌 때까지"로 켜 둔 채 휙이 끝나면 다음 실행(업데이트·재설치·로그인) 때 다시 켬(`keepAwakeRestore`, 시간 제한·디버그 실행은 되살리지 않음). 켜고 끈 일은 출처(shortcut·command·footer·menu·settings·timer·restore)와 함께 notice 로그(category "power")로 디스크에 남음 — `log show --predicate 'subsystem == "dev.papig.hwik" AND category == "power"'`.
  잠에서 깨면 `expireIfNeeded`. 테스트는 가짜 `PowerAssertions`로(실제 전원 설정을 건드리지 않게).
- `App/TerminalEnv` (2026-12-06) 터미널에서 `open`으로 띄우면 그 세션 변수(HERDR_*·TMUX·GHOSTTY_*·TERM_PROGRAM 등)가 휙에 들어오고
  휙이 여는 앱·스크립트까지 물려받았다(실측: herdr 패널에서 `open` → 10개). `main()` 맨 처음에 `unsetenv`, 지운 목록은
  `cleared terminal env:` 로그. `install.sh`의 `open`도 같은 변수를 빼고 실행. 목록은 dusktty `pty.rs` INHERITED + 터미널 종류 변수.
  `ps eww`는 처음 환경을 보여 주므로 지운 뒤에도 남아 보인다(확인은 로그로).
- 메인 메뉴(편집 ⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A, 윈도우 ⌘W, 설정 ⌘,)를 단다 — 메뉴 막대엔 안 보이지만 이게 없으면 글 칸에서 복사·붙여넣기가 안 됨.
- `Search/SearchItem` 초성 키: 띄어쓰기 있는 이름은 붙인 초성도(시스템 설정 → `ㅅㅅㅌㅅㅈ`, 2026-11-29 M6에서 발견).
- `Panel/Toast` 동작 결과 짧은 알림(1.4초).
- `Panel/FooterView` 하단 띠(Raycast처럼): 왼쪽 휙 아이콘·모드 이름·바로가기(검색 화면: `FooterItem` 중 설정 → 일반에서 고른 것 —
  클립보드(전역 단축키)·스니펫 ⇧⌘S·파일 검색 ⇧⌘F·잠자기 방지 ⇧⌘A·설정 ⌘,, 기본은 클립보드·잠자기 방지·설정, UserDefaults `footerShows.<이름>`,
  숨겨도 단축키는 동작. 잠자기 방지가 켜지면 초록 점 + 진한 글자. 자리가 모자라면 뒤에서부터 글자를 접고 점 붙은 항목은 마지막에 /
  다른 모드: 뒤로·닫기 esc),
  오른쪽 선택 항목별 키 안내(`LauncherController.hints(for:)`), 눌러도 동작. ↩는 글꼴이 가늘어 SF Symbol `return`으로 그림.
  ⌘,는 설정 창을 연다. 머리글은 구역 이름만.
- 화면 확인 시 **외부 모니터**가 연결돼 있으면 패널은 마우스가 있는 화면에 뜬다 → `screencapture -x main.png ext.png`로 둘 다 찍기.

## 디자인 (2026-11-29 1차)
- 패널 760pt, 모서리 16(continuous), 테두리는 모양별 흰/검 10~12%(`PanelBackground`, cgColor는 모양 바뀔 때 다시 정함).
- 결과 줄 48pt(계산 결과는 68pt 강조 줄: 큰 결과 + `Calculator.pretty` 식), 선택 = 은은한 회색(글자색 그대로).
  오른쪽 = 종류(앱·명령·창 관리·스크립트·파일·폴더), ⌘를 누르고 있으면 ⌘1…⌘9(flagsChanged 로컬 모니터).
- 아이콘: 앱·파일은 시스템 아이콘, 명령·스크립트·계산기·동작은 색 타일(`IconCache.tile`: 클립보드 파랑, 파일 주황,
  창 보라, 스크립트 초록, 계산·클립 흑연, 휴지통·권한 빨강). 표준 앱 폴더의 앱은 부제에 경로를 쓰지 않는다.
- 클립보드 모드 = 목록 42% + `ClipPreviewView`(전체 글·이미지·파일 목록 + 출처/복사 시각/크기). 미리보기 칸은 폭을 늘
  고정하고 평소엔 패널 바깥으로 밀어 둔다(폭 0이면 안쪽 제약 충돌 → AppKit이 엉뚱한 제약을 버려 칸이 틀어졌음).
  정보 칸 높이는 `fittingSize`로 직접 고정(스택 hugging만으론 남는 높이를 다 차지함, 잴 때는 높이 제약을 잠시 풀 것).
- 메뉴 막대 아이콘 = 별똥별 템플릿(작은 머리 + 휘며 옅어지는 꼬리). 큰 공 + 삼각형 꼬리는 "콘 아이스크림" 같다는 지적.
- 화면 확인: `-HwikDebugAppearance dark|light`(이 앱만), 스크린샷은 외부 모니터 포함 `screencapture -x main.png ext.png`.

## 개발용 실행 인자 (DEBUG 빌드만)
- `open -n build/dd/Build/Products/Debug/Hwik.app --args -HwikDebugQuery 'c|ch|ㅋㅋㅇㅌ' -HwikDebugDelay 2`
  → 색인 후 2초 뒤 패널을 띄우고 `|`로 나눈 입력을 0.4초 간격으로 넣는다. 로그 `query N results: search X ms, total Y ms`.
  화면 확인은 이 상태에서 `screencapture -x`. `-HwikDebugMode clipboard|files`로 모드 지정, `-HwikDebugGap 1.5`로 간격,
  `-HwikDebugActions YES`면 마지막에 ⌘K(동작 목록). 모드는 `clipboard|files|snippets`.
- `-HwikDebugSettings general|clipboard|snippets|windows|scripts` → 패널 대신 설정 창(`-HwikDebugQuery`도 같이 줘야 뜸). `-HwikDebugSnippetsFile 경로` → 시험용 스니펫 파일
  (실제 `~/.config/hwik/snippets.json`을 건드리지 않게).
- `-HwikDebugDown N` → 마지막 입력 뒤 ↓를 N번(실제 ↓와 같은 코드, "모두 보기" 확인: 제안 4개면 4 = 그 줄, 5 = 펼침).
- `-HwikDebugKeepAwake YES` → 잠자기 방지를 켠 채로(하단 점 확인용). `-footerShows.snippets YES` 처럼 하단 바로가기도 이번 실행만 바꿀 수 있다.
  `-HwikDebugQuery`가 있으면 단축키 등록 실패 경고를 띄우지 않는다(설치된 휙이 같은 단축키를 쥐고 있어도 화면이 막히지 않게).
  설치된 휙(/Applications)은 끄지 말 것 — 시험용만 `pkill -f build/.../Debug/Hwik.app` 처럼 경로로 골라 끈다.
- `-HwikLanguage en` → 이번 실행만 그 언어(저장 안 함). `-HwikDebugSwitchLanguage ko` → 설정 창을 띄우고 3초 뒤 전환(저장 안 함, 바로 바뀌는지 확인).

## 규칙
- 패널 표시 시간은 `shown in N ms` 로그로 확인(목표 50ms 미만). M1 실측(2026-11-29, 앱 121개): 색인 52~112ms,
  아이콘 미리 읽기 75ms, 빈 패널 첫 표시 28.6ms(warmUp 후), 글자 하나당 검색 1~4.5ms·화면까지 11~35ms.
- `IconCache`: 아이콘을 32pt(64px) 비트맵으로 미리 그린다. `rep.size`는 컨텍스트를 만들기 **전에** 정할 것
  (뒤에 정하면 왼쪽 아래 1/4에만 그려짐 — 실제로 한 번 났음, 테스트 있음).
- 단위 테스트 호스트로 뜨면(`XCTestConfigurationFilePath`) 단축키·색인·메뉴 막대를 건너뛴다(실행 중인 휙과 단축키가 겹쳐 경고창이 뜸).
- **자동 시험에서 `osascript ... keystroke`/`key code` 금지**: 패널이 아니라 맨 앞 앱(작업 중인 터미널)으로 가고,
  패널은 resignKey로 닫힌다. Esc가 터미널 세션을 끊을 수 있다. 단축키(⌥Space) 발동 확인까지만 osascript를 쓰고,
  입력·Esc는 사람이 확인하거나 앱 안 테스트로 한다.
- 클립보드 테스트는 반드시 `NSPasteboard.withUniqueName()` + 임시 폴더. `.general`(사용자 실제 클립보드)과
  실제 `clips.sqlite`는 건드리지 않는다. 손으로 확인할 때 `pbcopy`를 쓰면 먼저 `osascript -e 'clipboard info'`로
  지금 내용을 확인하고, 끝나면 시험 기록을 지우고 원래대로 돌려놓는다.
- **⌘V 보내기(`Paster.sendCommandV`)·← 보내기(`sendLeftArrow`)는 자동 시험 금지** — 맨 앞 앱(작업 중인 터미널)에 들어간다.
  스니펫 붙여넣기·단축키 녹화는 사람이 확인.
