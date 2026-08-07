#!/bin/zsh
# Kindle Life.app をビルドして dist/ に作成する（Apple Silicon + Intel のユニバーサルバイナリ）
#   ./build.sh                          # ad-hoc署名（自分のMacで動かす用）
#   IDENTITY="Developer ID Application: ..." ./build.sh   # 配布用署名
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --triple arm64-apple-macosx
swift build -c release --triple x86_64-apple-macosx

APP="dist/Kindle Life.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

lipo -create \
    ".build/arm64-apple-macosx/release/KindleLife" \
    ".build/x86_64-apple-macosx/release/KindleLife" \
    -output "$APP/Contents/MacOS/KindleLife"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "Resources/AppIcon.icns" ]]; then
    cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# 署名: IDENTITY指定 > Developer ID自動検出 > ad-hoc
if [[ -z "${IDENTITY:-}" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')"
fi
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
codesign -dv "$APP" 2>&1 | grep "Authority=" | head -1 || true
echo "完成: $APP"
