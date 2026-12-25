<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="휙 앱 아이콘">
</p>

<h1 align="center">휙</h1>

<p align="center">
  키보드로 빠르게 쓰는 macOS 런처.<br>
  앱 실행, 계산, 클립보드 기록, 스니펫, 창 관리, 스크립트를 한곳에서.
</p>

<p align="center">
  <a href="https://github.com/papig-dev/hwik/releases/latest"><img src="https://img.shields.io/github/v/release/papig-dev/hwik?label=download" alt="최신 릴리스"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 이상">
  <img src="https://img.shields.io/badge/Apple%20silicon-only-lightgrey" alt="Apple silicon only">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/papig-dev/hwik" alt="MIT 라이선스"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>한국어</b>
</p>

<p align="center">
  <img src="docs/images/ko-apps.png" width="760" alt="초성 검색: ㅋㅋㅇㅌ → 카카오톡">
</p>

## 기능

- **앱 실행**: 한글·영어 이름, 초성(`ㅋㅋㅇㅌ` → 카카오톡), 한영 오타(`초개ㅡㄷ` → Chrome)로 찾습니다. 자주 쓰는 앱이 위로 옵니다. 빈 검색 창에서는 제안 아래 **모두 보기**(↓)로 앱·명령 전체를 둘러볼 수 있습니다.
- **계산기**: `1,200*12+340`, `sqrt(16)` 같은 식을 계산하고 Return 키로 결과를 복사합니다.
- **클립보드 기록**: 글·이미지·파일을 기록하고 고정·검색·미리보기를 지원합니다. 비밀번호 관리자에서 복사한 것은 기록하지 않습니다. 보관 개수·기간은 설정 → 클립보드에서 정합니다.
- **스니펫**: 이름·키워드로 찾아 붙여넣습니다. `{date}` `{time}` `{clipboard}` `{cursor}`를 채우고, 원래 클립보드는 되돌립니다.
- **창 관리**: 창을 절반, 1/4, 최대화, 가운데, 다음 화면으로 옮깁니다. 기본 단축키는 Rectangle과 같습니다(⌃⌥ + 화살표).
- **파일**: `'`로 시작하면 Spotlight로 찾습니다. ⌘K로 Finder에서 보기, 훑어보기, 이동, 경로 복사, 휴지통으로 이동.
- **스크립트**: `~/.config/hwik/scripts`에 파일을 넣으면 명령이 됩니다. Alfred Script Filter JSON도 지원합니다.
- **시스템 명령**: 잠자기, 화면 잠금, 화면 끄기, 화면 보호기, 디스크 모두 꺼내기, 휴지통 비우기, 재시동, 시스템 종료, 로그아웃. 재시동·시스템 종료·로그아웃은 macOS 확인창이 먼저 뜨고, 휴지통 비우기는 휙이 먼저 묻습니다(비어 있으면 알려만 줍니다).
- **잠자기 방지**: `caffeinate`처럼 끌 때까지, 또는 30분~2시간 동안 맥이 잠들지 않게 합니다. 검색 창에서 ⇧⌘A로 켜고 끄며, 켜져 있으면 하단에 초록 점이 보입니다. 화면은 꺼져도 작업은 계속되며, 화면도 켜 두게 할 수 있습니다. 끌 때까지 켜 둔 채 휙이 다시 시작되면(업데이트·로그인) 다시 켜집니다.
- **언어**: 한국어·영어. JSON 언어팩으로 다른 언어도 넣을 수 있습니다.

<p align="center">
  <img src="docs/images/ko-snippets.png" width="640" alt="스니펫과 붙여넣을 내용 미리보기"><br>
  <img src="docs/images/ko-typo.png" width="640" alt="한영 오타 검색: 초개ㅡㄷ → Chrome">
</p>

## 설치

1. [Releases](https://github.com/papig-dev/hwik/releases/latest)에서 `Hwik-x.y.z.dmg`를 받습니다.
2. 응용 프로그램 폴더로 옮기고 엽니다. 메뉴 막대에 별똥별 아이콘이 생깁니다.
3. ⌥Space를 누릅니다. macOS가 물어볼 수 있는 권한은 [권한](#권한)을 보세요.

Developer ID 서명, Apple 공증 완료.

## 단축키

| 동작 | 키 |
|---|---|
| 휙 열기 | ⌥Space |
| 클립보드 기록 | ⌃⌘V |
| 동작 | ⌘K |
| 훑어보기(파일) | ⌘Y |
| 잠자기 방지 켜기/끄기 | ⇧⌘A |
| 스니펫 | ⇧⌘S |
| 파일 검색 | ⇧⌘F |
| 설정 | ⌘, |

위 두 단축키는 설정에서 바꿀 수 있고, 휙 창 하단에 표시할 단축키도 설정 → 일반에서 고릅니다. ⌘Space를 쓰려면 Spotlight 단축키를 먼저 끄세요.

## 스크립트

예: `~/.config/hwik/scripts/wiki.sh`. 줄 끝 `#` 주석 앞에는 공백을 두 칸 이상 둡니다.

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
**폴더 열기**를 누르면 영어 원문 전체가 든 `_template.json`이 생깁니다. 빠진 문구는 영어로 나옵니다.

## 권한

기능을 처음 쓸 때 macOS가 묻습니다. 허용하지 않아도 나머지 기능은 그대로 됩니다.

| 권한 | 묻는 때 | 쓰는 곳 |
|---|---|---|
| 손쉬운 사용 | 클립보드 기록·스니펫을 처음 붙여넣거나 창 명령을 처음 쓸 때 | ⌘V 보내기, 창 옮기기 |
| 데스크탑·문서·다운로드 폴더 | 파일을 처음 검색할 때 | 그 폴더의 파일도 검색 결과에 넣기 |
| 전체 디스크 접근 권한(선택) | 위 폴더 접근을 거절했을 때만. 휙이 설정 바로가기를 띄웁니다 | 위와 같음 |
| 자동화(Finder, loginwindow) | 휴지통 비우기·재시동·시스템 종료·로그아웃을 처음 쓸 때 | Finder에 휴지통이 비었는지 확인하고 비우기 요청, macOS 재시동·종료·로그아웃 확인창 띄우기 |

- 응용 프로그램 폴더에서 처음 열면 로그인 시 실행을 켭니다. 그래서 macOS가 "로그인 항목이 추가됨" 알림을 띄웁니다. 설정 → 일반에서 끌 수 있습니다.
- 잠자기 방지는 권한이 필요 없습니다.
- 화면 기록, 입력 모니터링 권한은 쓰지 않습니다. 전역 단축키는 표준 단축키 API를 씁니다.
- 휙은 네트워크에 연결하지 않습니다. 클립보드 기록과 스니펫은 이 맥에만 있습니다. 직접 넣은 스크립트는 사용자 권한으로 실행되며, 스크립트가 하는 일에 따라 macOS가 따로 물을 수 있습니다.

## 소스에서 빌드

```bash
brew install xcodegen
xcodegen generate
xcodebuild -scheme Hwik -configuration Release -derivedDataPath build/dd build \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-
```

마지막 줄은 로컬 서명이라 개발자 계정이 없어도 됩니다. 공증 DMG는 `scripts/release.sh`로 만듭니다(Developer ID 인증서와 App Store Connect API 키 필요).

## 라이선스

[MIT](LICENSE) © papig.dev
