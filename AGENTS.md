# 휙 / Hwik — 에이전트 안내

macOS 메뉴 막대 런처. Raycast의 무료 핵심 기능(클립보드·스니펫·창 관리)과 Alfred의 장점(워크플로·파일 작업·가벼움)을 합쳤고,
한국어 입력(초성·한영 오타 검색)이 강점이다. 계정·클라우드·AI 기능은 넣지 않는다.

- 번들 ID `dev.papig.hwik`, 서명 팀 `GBN9T65259`, 공개 저장소 github.com/papig-dev/hwik(MIT), 공증 DMG로 배포
- Swift + AppKit(패널·목록·단축키·접근성) + SwiftUI(설정 창), **XcodeGen**(`project.yml`이 소스), arm64 전용, macOS 14+
- **샌드박스 없음**(창 조작·스크립트·키 보내기 때문). App Store 배포는 하지 않는다.
- 대화·커밋 메시지·문서는 **한국어**.

## 문서 지도
| 파일 | 내용 |
|---|---|
| `AGENTS.md`(이 파일) | 시작용 요약: 빌드·릴리스 절차, 지켜야 할 규칙, 현재 상태와 다음 할 일 |
| `CLAUDE.md` | 모듈별 상세 구현 메모, 실측값, 겪은 함정, 개발용 실행 인자(`-HwikDebug…`) |
| `DESIGN.md` | 설계·1차 범위·마일스톤 |
| `README.md` / `README.ko.md` | 사용자용 소개(기능이 바뀌면 같이 고친다) |

작업을 마치면 이 파일의 "현재 상태"와 `CLAUDE.md`의 해당 모듈 메모를 같이 갱신한다.

## 빌드·테스트·설치
- 파일을 추가·삭제하면 `xcodegen generate`부터 실행한다. `Hwik.xcodeproj`는 git에 없다.
- 빌드: `xcodebuild -project Hwik.xcodeproj -scheme Hwik -derivedDataPath build/dd build`, 테스트는 마지막 인자를 `test`로 바꾼다(0.1.5 기준 134개).
- Debug 실행: `open build/dd/Build/Products/Debug/Hwik.app`. 메뉴 막대에 별똥별 아이콘이 뜨고 Dock 아이콘은 없다.
  설치본과 단축키가 겹치므로 시험할 때는 개발용 실행 인자를 쓴다(`CLAUDE.md` 참고).
  끌 때는 경로로 골라 끈다: `pkill -f build/dd/Build/Products/Debug/Hwik.app`.
- **이 맥에 설치**: `./scripts/install.sh`. Release 빌드를 `/Applications/Hwik.app`으로 바꿔 넣고 실행한다.
  이 빌드는 Apple Development 인증서로 서명되며, 손쉬운 사용·폴더 권한이 이 서명에 묶여 재설치해도 유지된다.
  터미널 세션 변수(HERDR_*·TMUX·GHOSTTY_* 등)를 뺀 채로 `open`한다.
- 로그: `/usr/bin/log show --last 1m --info --predicate 'subsystem == "dev.papig.hwik"' --style compact`
  - zsh의 `log`는 셸 내장 명령이라 `/usr/bin/log`로 불러야 한다.
  - `.debug` 로그는 디스크에 남지 않으므로 확인할 로그는 `.info` 이상으로 남긴다.
- 화면 확인: `screencapture -x main.png ext.png`. 외부 모니터가 있으면 패널은 마우스가 있는 화면에 뜬다.
  herdr 패널 안에서 캡처가 실패하면 화면 기록 권한을 `/opt/homebrew/bin/herdr`에 준다.
  herdr 서버가 launchd 아래로 떨어져 나가 있어서 macOS가 권한을 herdr 실행 파일 기준으로 본다.

## 릴리스 절차 (GitHub 릴리스 = 공증 DMG)
GitHub Actions는 쓰지 않는다. Developer ID 인증서와 공증 키가 이 맥에만 있으므로 DMG는 로컬에서 만들어 릴리스에 첨부한다.

1. **3축 점검**: 코드 버그 / 출시·보안·라이선스·배포물 / UX를 서브에이전트로 병렬 점검한다.
   핵심 주장은 직접 재현·검증하고 고친 뒤 사용자에게 보고하고 승인을 받는다. 사용자가 따로 말하지 않아도 하는 단계다.
2. `project.yml`의 `MARKETING_VERSION`을 올리고 테스트 통과를 확인한 뒤 커밋한다(제목 `Hwik X.Y.Z`).
3. `scripts/release.sh`를 실행한다. 공증용 `ASC_KEY_PATH`/`ASC_KEY_ID`/`ASC_ISSUER` 환경 변수가 필요하며, 키 값은 저장소에 적지 않는다.
   스크립트가 하는 일:
   - Developer ID로 서명
   - 앱 공증·스테이플
   - DMG 서명·공증·스테이플
   - `spctl` 검사
   - SHA-256 출력

   결과물은 `build/release/Hwik-X.Y.Z.dmg`다.
4. 직접 확인할 것:
   - `codesign -dv`에 `Developer ID Application … (GBN9T65259)`가 나온다.
   - entitlements는 `automation.apple-events` 하나뿐이고 `get-task-allow`가 없다.
   - `stapler validate`가 통과한다.
   - 버전과 arm64가 맞다.
5. 순서대로 올린다:
   - `git push`로 main을 올린다.
   - `git tag -a vX.Y.Z -m "Hwik X.Y.Z"`로 태그를 만들고 푸시한다.
   - `gh release create vX.Y.Z build/release/Hwik-X.Y.Z.dmg --title "Hwik X.Y.Z" --notes-file <노트> --verify-tag`
6. 릴리스 노트는 한국어 목록, 영어 목록, 마지막 줄 `SHA-256: …` 순서로 쓴다. 바뀐 것만 짧게 적는다.
7. `gh release download`로 DMG를 다시 받아 SHA-256이 로컬 파일과 같은지 확인한다.
- **DMG 빌드는 이 맥에 설치하지 않는다.** 서명이 Developer ID로 바뀌면 손쉬운 사용 권한을 다시 줘야 한다. 이 맥에는 `install.sh`만 쓴다.
- 서명 주체: 개인 개발자 계정(팀 GBN9T65259)의 Developer ID다. papig.dev는 브랜드 이름이고 별도 법인 계정은 없다.
  인증서에는 개인 이름이 보이며, 사용자는 이 방식을 유지하기로 했다(2026-12-06).

## 지켜야 할 것 (자동 시험·안전)
- `osascript`로 `keystroke`/`key code`를 보내지 않는다. 키가 패널이 아니라 맨 앞 앱(작업 중인 터미널)으로 들어가고,
  Esc가 터미널 세션을 끊을 수 있다.
- ⌘V 보내기(`Paster.sendCommandV`)와 ← 보내기(`sendLeftArrow`)는 자동 시험하지 않는다. 붙여넣기와 단축키 녹화는 사람이 확인한다.
- **시스템 명령을 자동 시험에서 실행하지 않는다**: 재시동·시스템 종료·로그아웃·휴지통 비우기·잠자기·화면 잠금.
- 클립보드 테스트는 `NSPasteboard.withUniqueName()`과 임시 폴더로만 한다.
  사용자 클립보드(`.general`)와 실제 `clips.sqlite`는 건드리지 않는다.
- `~/.config/hwik/scripts`의 실제 스크립트와 `~/.config/hwik/snippets.json`은 자동으로 실행하거나 고치지 않는다.
  스니펫 시험에는 `-HwikDebugSnippetsFile`을 쓴다.
- 설치된 휙(`/Applications/Hwik.app`)은 끄지 않는다.
- 잠자기 방지 테스트는 가짜 `PowerAssertions`로 한다(실제 전원 설정을 건드리지 않게).
- herdr 패널 안에서 하위 프로세스를 시험할 때는 `HERDR_*` 변수를 전부 지운다.
  `HERDR_SOCKET_PATH`가 남아 있으면 실제 herdr 서버가 멈출 수 있다.
- plist 검사에 `plutil -extract <키> json|xml1|binary1`을 `-o` 없이 쓰지 않는다. 원본 파일을 덮어쓴다.
  단일 값은 `raw`로 꺼내고, 전체는 `plutil -p`로 본다.

## 작업 규칙
- **커밋·푸시는 사용자가 요청할 때만** 한다. main에 바로 커밋하고, 이력은 합치지 않으며, force push는 하지 않는다.
- 커밋 메시지는 한국어 제목 한 줄, **빈 줄**, 본문 순서로 쓴다. 공개 저장소이므로 커밋마다 개인정보(이메일·실명·전화)가 들어가지 않았는지 본다.
- 화면 글자는 전부 `L("키")`로 쓴다. 새 글자는 `Hwik/Resources/Lang/lang-ko.json`과 `lang-en.json`에 같은 키, 같은 `{자리표시}`로 넣는다(`L10nPackTests`가 검사).
- 시스템 동작 이름은 macOS 한국어 표기를 따른다. 예: "재시작"이 아니라 **"재시동"**. 다른 이름은 `*.aliases`에 검색어로 넣는다.
- 패널 표시 목표는 50ms 미만이다(`shown in N ms` 로그). 빈 입력 첫 검색이 느려지지 않았는지 본다.
- 점검·개선 요청을 받으면 서로 다른 축(코드·버그 / UX·제품)으로 서브에이전트를 병렬로 투입한다.
  보고는 그대로 옮기지 말고 직접 재현·검증한 뒤 한다.

## 현재 상태 (2026-12-25)
- **최신 공개 버전 0.1.5**(2026-12-06, 커밋 `fd8f987`, 태그 `v0.1.5`): https://github.com/papig-dev/hwik/releases/tag/v0.1.5
  - DMG SHA-256 `f22aa859a8fb018d1d34607ea0f2a5309882b9ee0a0f1d767640ab22cf3ea06a`
  - 포함된 변경:
    - 시스템 명령 9개
    - 빈 검색 창 제안 아래 "모두 보기"(↓로 앱·명령 전체 펼치기)
    - 잠자기 방지 복원
    - 터미널 세션 변수 지우기(`TerminalEnv`)
- 이전 릴리스: 0.1.4(2026-12-02), 0.1.3(2026-11-30)
- 작업 트리는 0.1.5 이후 깨끗하다. 진행 중인 기능은 없다.
- 이 맥의 설치본은 개발용 서명(Apple Development) 빌드다.

## 다음 후보 (아직 요청 전)
- **웹 검색 키워드**: 예를 들어 `g 검색어`로 브라우저 검색을 띄운다. 오래된 후보다.
- **모두 보기 다듬기**:
  - 앱/명령/스크립트/스니펫 구역 머리글
  - 긴 목록 이동(⌘↑↓, PageUp/PageDown)
- **휴지통 비우기**: 휴지통이 이미 비어 있어도 확인창이 뜬다. 비었으면 짧은 알림만 띄운다.
- **영어 부제 문구**: 일부 표현을 통일한다.
- **잠자기·화면 끄기**: `pmset` 종료 코드를 확인해 실패를 알린다.
