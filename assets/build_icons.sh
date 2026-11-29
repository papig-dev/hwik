#!/bin/zsh
# 앱 아이콘 묶음 생성. 확정 안 = s(밤하늘 별똥별, 2026-11-29 사용자 선택). 각 크기를 직접 그린다(축소보다 선명).
# 64px 이하는 자잘한 별·불티·빛살을 빼고 꼬리를 굵게 그린다(make_icon.swift의 small).
set -e
cd "$(dirname "$0")/.."
V=${1:-s}
I=Hwik/Resources/Assets.xcassets/AppIcon.appiconset
swift assets/make_icon.swift $V assets/icon-1024.png 1024
for spec in 16:16x16 32:16x16@2x 32:32x32 64:32x32@2x 128:128x128 256:128x128@2x 256:256x256 512:256x256@2x 512:512x512 1024:512x512@2x; do
  px=${spec%%:*}; name=${spec#*:}
  swift assets/make_icon.swift $V $I/icon_$name.png $px
done
echo "done: $I"
