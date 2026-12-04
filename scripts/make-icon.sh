#!/bin/bash
# Mine.app 아이콘 생성: MakeIcon.swift로 1024px PNG → iconset → Mine.icns
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift scripts/MakeIcon.swift

cd resources
rm -rf Mine.iconset
mkdir Mine.iconset
P=Mine-1024.png
sips -z 16 16 $P --out Mine.iconset/icon_16x16.png >/dev/null 2>&1
sips -z 32 32 $P --out Mine.iconset/icon_16x16@2x.png >/dev/null 2>&1
sips -z 32 32 $P --out Mine.iconset/icon_32x32.png >/dev/null 2>&1
sips -z 64 64 $P --out Mine.iconset/icon_32x32@2x.png >/dev/null 2>&1
sips -z 128 128 $P --out Mine.iconset/icon_128x128.png >/dev/null 2>&1
sips -z 256 256 $P --out Mine.iconset/icon_128x128@2x.png >/dev/null 2>&1
sips -z 256 256 $P --out Mine.iconset/icon_256x256.png >/dev/null 2>&1
sips -z 512 512 $P --out Mine.iconset/icon_256x256@2x.png >/dev/null 2>&1
sips -z 512 512 $P --out Mine.iconset/icon_512x512.png >/dev/null 2>&1
cp $P Mine.iconset/icon_512x512@2x.png
iconutil -c icns Mine.iconset -o Mine.icns
rm -rf Mine.iconset
echo "Generated: $(pwd)/Mine.icns"