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
  <img src="https://img.shields.io/badge/Apple%20silicon-only-lightgrey" alt="Apple silicon only">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/papig-dev/hwik" alt="MIT License"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/en-apps.png" width="760" alt="App search">
</p>

## Features

- **Apps**: search by name, Korean initial consonants (`ㅋㅋㅇㅌ` → KakaoTalk) or names typed in the Korean layout (`초개ㅡㄷ` → Chrome). Frequently used apps rank first. On an empty search, **Show All** (↓) below the suggestions lists every app and command.
- **Calculator**: type `1,200*12+340` or `sqrt(16)`. Return copies the result.
- **Clipboard history**: text, images and files, with pinning, search and preview. Password manager copies are never recorded. Set how many and how long to keep in Settings → Clipboard.
- **Snippets**: search by name or keyword and paste. Fills `{date}` `{time}` `{clipboard}` `{cursor}` and restores your clipboard.
- **Window management**: halves, quarters, maximize, center, next display. Default shortcuts match Rectangle (⌃⌥ + arrows).
- **Files**: start with `'` to search with Spotlight. ⌘K opens actions: Show in Finder, Quick Look, Move to…, Copy Path, Move to Trash.
- **Scripts**: drop a file in `~/.config/hwik/scripts` and it becomes a command. Alfred Script Filter JSON works.
- **System commands**: Sleep, Lock Screen, Turn Off Display, Screen Saver, Eject All Disks, Empty Trash, Restart, Shut Down and Log Out. Restart, Shut Down and Log Out show the macOS confirmation first; Empty Trash asks first, unless the Trash is already empty.
- **Keep Awake**: like `caffeinate`, keeps your Mac from sleeping until you turn it off or for 30 min–2 h. Toggle it with ⇧⌘A in the search panel; a green dot in the bottom bar shows it's on. The display can sleep while work continues, or stay on if you choose. If it was on until turned off, it comes back on after Hwik restarts (update or login).
- **Languages**: English and Korean, plus your own JSON language packs.

<p align="center">
  <img src="docs/images/en-snippets.png" width="640" alt="Snippets with a live preview"><br>
  <img src="docs/images/en-calc.png" width="640" alt="Calculator">
</p>

## Install

1. Download `Hwik-x.y.z.dmg` from [Releases](https://github.com/papig-dev/hwik/releases/latest).
2. Move Hwik to Applications and open it. A shooting-star icon appears in the menu bar.
3. Press ⌥Space. See [Permissions](#permissions) for what macOS may ask.

Signed with Developer ID and notarized by Apple.

## Shortcuts

| Action | Keys |
|---|---|
| Open Hwik | ⌥Space |
| Clipboard history | ⌃⌘V |
| Actions | ⌘K |
| Quick Look (files) | ⌘Y |
| Keep Awake on/off | ⇧⌘A |
| Snippets | ⇧⌘S |
| Search Files | ⇧⌘F |
| Settings | ⌘, |

You can change the first two in Settings, and choose which ones appear in the bottom bar (Settings → General). To use ⌘Space, turn off the Spotlight shortcut first.

## Scripts

Example: `~/.config/hwik/scripts/wiki.sh`. Put two or more spaces before a trailing `#` comment.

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
| Automation (Finder, loginwindow) | You first run Empty Trash, Restart, Shut Down or Log Out | Asking Finder whether the Trash is empty and to empty it, and asking macOS to show its restart, shut down or log out dialog |

- On first launch from Applications, Hwik turns on Launch at Login, so macOS shows a "Login Item Added" notice. Turn it off in Settings → General.
- Keep Awake needs no permission.
- Hwik does not need Screen Recording or Input Monitoring. Global shortcuts use the standard hotkey API.
- Hwik makes no network connections. Clipboard history and snippets stay on your Mac. Scripts you add run with your permissions and may trigger their own prompts.

## Build from source

```bash
brew install xcodegen
xcodegen generate
xcodebuild -scheme Hwik -configuration Release -derivedDataPath build/dd build \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-
```

The last line signs locally; no developer account needed. `scripts/release.sh` builds the notarized DMG; it needs a Developer ID certificate and an App Store Connect API key.

## License

[MIT](LICENSE) © papig.dev
