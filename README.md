<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Hwik app icon">
</p>

<h1 align="center">Hwik</h1>

<p align="center">
  A fast, keyboard-first launcher for macOS.<br>
  Apps, calculator, clipboard history, snippets, window management and scripts in one panel.
</p>

<p align="center">
  <a href="https://github.com/papig-dev/hwik/releases/latest"><img src="https://img.shields.io/github/v/release/papig-dev/hwik?label=download" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-only-lightgrey" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/papig-dev/hwik" alt="MIT License"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/en-snippets.png" width="760" alt="Snippets with a live preview">
</p>

## Features

- **Apps**: search by name; frequently used apps rank first. Also matches Korean initial consonants (`ㅋㅋㅇㅌ` → KakaoTalk) and names typed in the Korean layout (`초개ㅡㄷ` → Chrome).
- **Calculator**: type `1,200*12+340` or `sqrt(16)`. Return copies the result.
- **Clipboard history**: text, images and files, with pinning, search and preview. Password manager copies are never recorded.
- **Snippets**: find by name or keyword, then paste. Fills `{date}` `{time}` `{clipboard}` `{cursor}`, then restores your clipboard.
- **Window management**: halves, quarters, maximize, center, next display. Default shortcuts match Rectangle (⌃⌥ + arrows).
- **Files**: start with `'` to search with Spotlight. ⌘K opens actions: reveal, Quick Look, move, copy path, trash.
- **Scripts**: drop a file in `~/.config/hwik/scripts` and it becomes a command. Alfred Script Filter JSON works.
- **Languages**: English and Korean, plus your own JSON language packs.

<p align="center">
  <img src="docs/images/en-apps.png" width="640" alt="App search"><br>
  <img src="docs/images/en-calc.png" width="640" alt="Calculator">
</p>

## Install

1. Download `Hwik-x.y.z.dmg` from [Releases](https://github.com/papig-dev/hwik/releases/latest).
2. Move Hwik to Applications and open it. A shooting-star icon appears in the menu bar.
3. Press ⌥Space. See [Permissions](#permissions) for what macOS may ask.

The app is signed with Developer ID and notarized by Apple.

## Shortcuts

| Action | Keys |
|---|---|
| Open Hwik | ⌥Space |
| Clipboard history | ⌃⌘V |
| Actions | ⌘K |
| Quick Look (files) | ⌘Y |
| Settings | ⌘, |

Change them in Settings. To use ⌘Space, turn off the Spotlight shortcut first.

## Scripts

```bash
#!/bin/bash
# @hwik.title    Search the wiki
# @hwik.keyword  wiki
# @hwik.mode     silent      # silent | copy | paste | list
# @hwik.argument required    # none | optional | required
# @hwik.icon     book        # SF Symbol
open "https://wiki.example.com/search?q=$1"
```

## Language packs

Choose a language in Settings → General → Language. To add one, save `~/.config/hwik/lang/<code>.json`.
**Open Folder** writes `_template.json` with every English string. Missing strings fall back to English.

## Permissions

macOS asks for these the first time a feature needs them. Everything else works without them.

| Permission | Asked when | Used for |
|---|---|---|
| Accessibility | You first paste from clipboard history or a snippet, or run a window command | Sending ⌘V and moving windows |
| Desktop, Documents and Downloads folders | You first search files | Including those folders in file results |
| Full Disk Access (optional) | Only if you declined the folders above; Hwik shows a link to the setting | Same as above |

- On first launch from Applications, Hwik turns on Open at Login, so macOS shows a "Login Item Added" notice. Turn it off in Settings → General.
- Hwik does not need Screen Recording, Input Monitoring or Automation. Global shortcuts use the standard hotkey API.
- Hwik makes no network connections. Clipboard history and snippets stay on your Mac. Scripts you add run with your permissions.

## Build from source

```bash
brew install xcodegen
xcodegen generate
xcodebuild -scheme Hwik -configuration Release -derivedDataPath build/dd build \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-
```

The last line signs locally, so no developer account is needed. `scripts/release.sh` builds the notarized DMG; it needs a Developer ID certificate and an App Store Connect API key.

## License

[MIT](LICENSE) © papig.dev
