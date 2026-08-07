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
SIGN_ID="${IDENTITY:--}"

# MTPヘルパ同梱（現行世代Kindleの吸い出し用）。ビルド機にbrewのlibmtpがあるときだけ
LP="$(/opt/homebrew/bin/brew --prefix libmtp 2>/dev/null || true)"
LU="$(/opt/homebrew/bin/brew --prefix libusb 2>/dev/null || true)"
if [[ -n "$LP" && -n "$LU" && -f "$LP/lib/libmtp.9.dylib" ]]; then
    FW="$APP/Contents/Frameworks"
    mkdir -p "$FW"
    clang -O2 -o "$APP/Contents/MacOS/kindle-pull" mtp/kindle_pull.c \
        -I"$LP/include" -L"$LP/lib" -lmtp
    cp "$LP/lib/libmtp.9.dylib" "$FW/"
    cp "$LU/lib/libusb-1.0.0.dylib" "$FW/"
    chmod u+w "$FW"/*.dylib
    install_name_tool -change "$LP/lib/libmtp.9.dylib" "@rpath/libmtp.9.dylib" \
        "$APP/Contents/MacOS/kindle-pull" 2>/dev/null
    install_name_tool -add_rpath "@executable_path/../Frameworks" \
        "$APP/Contents/MacOS/kindle-pull" 2>/dev/null
    install_name_tool -id "@rpath/libmtp.9.dylib" "$FW/libmtp.9.dylib" 2>/dev/null
    install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$FW/libusb-1.0.0.dylib" 2>/dev/null
    install_name_tool -change "$LU/lib/libusb-1.0.0.dylib" "@rpath/libusb-1.0.0.dylib" \
        "$FW/libmtp.9.dylib" 2>/dev/null
    codesign --force --options runtime --sign "$SIGN_ID" "$FW/libusb-1.0.0.dylib" "$FW/libmtp.9.dylib" "$APP/Contents/MacOS/kindle-pull"
    echo "MTPヘルパを同梱（libmtp: $LP）"
else
    echo "注意: brewのlibmtpが無いためMTPヘルパ非同梱（現行世代Kindleの自動吸い出し不可）"
fi

codesign --force --options runtime --sign "$SIGN_ID" "$APP"
codesign -dv "$APP" 2>&1 | grep "Authority=" | head -1 || true
echo "完成: $APP"
