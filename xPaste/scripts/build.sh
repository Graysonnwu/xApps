#!/bin/zsh
# 构建 build/xPaste.app。只需要 Command Line Tools。
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --quiet
app="build/xPaste.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/xPaste "$app/Contents/MacOS/xPaste"
strip -x "$app/Contents/MacOS/xPaste"
if [[ ! -f Resources/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
# 钥匙串里有这张自签证书就用它，重装后系统还认得，不用重新给权限；没有就临时签名
cert="xApps Local Signing"; [[ "$(security find-identity -p codesigning)" == *"\"$cert\""* ]] || cert="-"
codesign --force --sign "$cert" --identifier app.xpaste.mac "$app"
echo "$PWD/$app"
