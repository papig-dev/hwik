# 휙 (Hwik)

macOS 런처입니다. 앱 실행, 계산, 클립보드 기록, 스니펫, 창 관리, 파일 검색, 스크립트를 한 창에서 합니다.
A launcher for macOS: apps, calculator, clipboard history, snippets, window management, file search and scripts in one panel.

- Apple silicon, macOS 14 이상 / Apple silicon, macOS 14 or later
- 한국어·영어, 언어팩 추가 가능 / Korean and English, more via language packs
- MIT 라이선스 / MIT License

[English](#english)

## 설치

[Releases](https://github.com/papig-dev/hwik/releases)에서 DMG를 받아 Hwik을 응용 프로그램 폴더로 옮기고 엽니다. 메뉴 막대에 별똥별 아이콘이 생깁니다.

## 기능

- **앱 실행**: 한글·영어 이름, 초성(`ㅋㅋㅇㅌ` → 카카오톡), 한영 오타(`초개ㅡㄷ` → Chrome)로 찾습니다. 자주 쓰는 앱이 위로.
- **계산기**: `2*(3+4)/7`, `sqrt(16)`, `1,000*3`. ↩로 결과를 복사합니다.
- **클립보드 기록**: 글·이미지·파일. 고정, 검색, 미리보기. 비밀번호 관리자의 복사는 기록하지 않습니다.
- **스니펫**: 런처에서 이름·키워드로 찾아 붙여넣습니다. `{date}` `{time}` `{clipboard}` `{cursor}` 등을 채우고, 원래 클립보드는 되돌립니다.
- **창 관리**: 반쪽·1/4·최대화·가운데·다른 화면. 기본 단축키는 Rectangle과 같습니다(⌃⌥←/→/↑/↓ 등). Rectangle이 실행 중이면 쉽니다.
- **파일**: `'`로 시작하면 Spotlight 파일 검색. 열기·Finder에서 보기·훑어보기·이동·경로 복사·휴지통(⌘K).
- **스크립트**: `~/.config/hwik/scripts`에 넣으면 명령이 됩니다. Alfred Script Filter JSON을 출력하면 결과 목록이 됩니다.

## 단축키

| 동작 | 키 |
|---|---|
| 휙 열기 | ⌥Space |
| 클립보드 기록 | ⌃⌘V |
| 동작 목록 | ⌘K |
| 훑어보기(파일) | ⌘Y |
| 설정 | ⌘, |

단축키는 설정에서 바꿉니다.

## 스크립트

```bash
#!/bin/bash
# @hwik.title    위키 검색
# @hwik.keyword  wiki
# @hwik.mode     silent      # silent | copy | paste | list
# @hwik.argument required    # none | optional | required
# @hwik.icon     book        # SF Symbol
open "https://wiki.example.com/search?q=$1"
```

## 언어팩

설정 → 일반 → 언어에서 고릅니다. 다른 언어는 `~/.config/hwik/lang/<코드>.json`으로 넣습니다.
"폴더 열기"를 누르면 영어 원문 전체가 든 `_template.json`이 생깁니다. 빠진 문구는 영어로 나옵니다.

## 권한

- 손쉬운 사용: 붙여넣기와 창 관리
- 전체 디스크 접근(선택): 보호된 폴더의 파일 검색

## 빌드

```bash
brew install xcodegen
xcodegen generate
xcodebuild -scheme Hwik -configuration Release -derivedDataPath build/dd build \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-     # 개발자 팀 없이 로컬 서명
```

공증 DMG: `scripts/release.sh` (Developer ID 인증서와 App Store Connect API 키 필요)

---

## English

### Install

Download the DMG from [Releases](https://github.com/papig-dev/hwik/releases), move Hwik to Applications and open it. A shooting-star icon appears in the menu bar.

### Features

- **Apps**: English and Korean names, Korean initial consonants and keyboard-layout typos. Frequent apps rank first.
- **Calculator**: `2*(3+4)/7`, `sqrt(16)`, `1,000*3`. ↩ copies the result.
- **Clipboard history**: text, images and files, with pinning, search and preview. Copies from password managers are not recorded.
- **Snippets**: find by name or keyword in the launcher, then paste. Fills `{date}` `{time}` `{clipboard}` `{cursor}` and more, and restores your clipboard.
- **Windows**: halves, quarters, maximize, center, other displays. Default shortcuts match Rectangle (⌃⌥←/→/↑/↓ etc.) and pause while Rectangle runs.
- **Files**: start with `'` for Spotlight file search, then open, reveal, Quick Look, move, copy path or trash (⌘K).
- **Scripts**: files in `~/.config/hwik/scripts` become commands. Print Alfred Script Filter JSON to get a result list.

### Shortcuts

| Action | Keys |
|---|---|
| Open Hwik | ⌥Space |
| Clipboard history | ⌃⌘V |
| Actions | ⌘K |
| Quick Look (files) | ⌘Y |
| Settings | ⌘, |

Change shortcuts in Settings.

### Language packs

Pick a language in Settings → General → Language. Add others as `~/.config/hwik/lang/<code>.json`.
"Open Folder" writes `_template.json` with every English string. Missing strings fall back to English.

### Permissions

- Accessibility: pasting and window management
- Full Disk Access (optional): searching protected folders

### Build

```bash
brew install xcodegen
xcodegen generate
xcodebuild -scheme Hwik -configuration Release -derivedDataPath build/dd build \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-     # ad-hoc signing, no developer team needed
```

Notarized DMG: `scripts/release.sh` (needs a Developer ID certificate and an App Store Connect API key)
