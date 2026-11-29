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
open /Applications/Hwik.app
echo "installed: $(defaults read /Applications/Hwik.app/Contents/Info.plist CFBundleShortVersionString)"
