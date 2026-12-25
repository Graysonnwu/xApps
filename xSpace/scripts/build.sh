#!/bin/zsh
# 构建 build/xSpace.app。只需要 Command Line Tools。
set -euo pipefail
cd "${0:A:h}/.."
app="build/xSpace.app"
rm -rf "$app"; mkdir -p "$app/Contents/"{MacOS,Resources}
if [[ ! -f Resources/AppIcon.icns ]]; then swift scripts/icon.swift build/AppIcon.iconset; iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns; fi
clang -Os -Wall -Wextra -mmacosx-version-min=26.0 -c Sources/Core/walk.c -o build/walk.o
swiftc -Osize -swift-version 5 -target arm64-apple-macos26.0 -import-objc-header Sources/Core/bridge.h Sources/Core/*.swift Sources/App/*.swift build/walk.o -o "$app/Contents/MacOS/xSpace"
strip -x "$app/Contents/MacOS/xSpace"
cp Resources/AppIcon.icns "$app/Contents/Resources/"; cp -R Resources/*.lproj "$app/Contents/Resources/"; cp Resources/Info.plist "$app/Contents/Info.plist"
# 钥匙串里有这张自签证书就用它，重装后系统还认得，不用重新给权限；没有就临时签名
cert="xApps Local Signing"; [[ "$(security find-identity -p codesigning)" == *"\"$cert\""* ]] || cert="-"
codesign --force --sign "$cert" --identifier app.xspace.mac "$app"
echo "$PWD/$app"
