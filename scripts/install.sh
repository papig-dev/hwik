#!/bin/zsh
# Release 빌드 → /Applications/Hwik.app 교체 → 실행. 처음 설치면 앱이 로그인 시 실행을 켠다.
set -e
cd "$(dirname "$0")/.."
xcodegen generate -q
xcodebuild -project Hwik.xcodeproj -scheme Hwik -configuration Release -derivedDataPath build/dd build -quiet
APP=build/dd/Build/Products/Release/Hwik.app
codesign --verify --deep --strict "$APP"
pkill -x Hwik 2>/dev/null || true
sleep 0.5
rm -rf /Applications/Hwik.app
ditto "$APP" /Applications/Hwik.app
# 터미널(herdr·tmux 등)에서 돌려도 그 세션 변수를 휙에 넘기지 않는다(앱도 시작할 때 지우지만 이중으로).
# 목록은 Hwik/App/TerminalEnv.swift와 같다.
strip=()
for v in ${(k)parameters[(I)(GHOSTTY_|HERDR_|TMUX|ITERM_|WEZTERM_|KITTY_|ALACRITTY_|ZELLIJ)*]} \
         TERM COLORTERM TERM_PROGRAM TERM_PROGRAM_VERSION TERM_SESSION_ID VTE_VERSION WT_SESSION WT_PROFILE_ID; do
  if [[ -n ${(P)v+x} ]]; then strip+=(-u "$v"); fi
done
env "${strip[@]}" open /Applications/Hwik.app
echo "installed: $(defaults read /Applications/Hwik.app/Contents/Info.plist CFBundleShortVersionString)"
