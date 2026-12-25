#!/bin/zsh
# 构建 build/xAwake.app。只需要 Command Line Tools。
set -euo pipefail
cd "${0:A:h}/.."
app="build/xAwake.app"
rm -rf "$app"
mkdir -p "$app/Contents/"{MacOS,Frameworks,Resources}
clang -Os -Wall -Wextra -Wno-unused-parameter -Wno-unknown-attributes -mmacosx-version-min=26.0 Sources/{main,agent}.c \
  -framework CoreGraphics -framework CoreFoundation -framework IOKit -o "$app/Contents/MacOS/xAwake"
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -emit-library -module-name xAwakeUI Sources/*.swift -o "$app/Contents/Frameworks/libxAwakeUI.dylib"
find "$app/Contents/Frameworks" -type f ! -name "*.dylib" -delete
strip -x "$app/Contents/MacOS/xAwake" "$app/Contents/Frameworks/libxAwakeUI.dylib"
if [[ ! -f Resources/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
# 钥匙串里有这张自签证书就用它，重装后系统还认得，不用重新给权限；没有就临时签名
cert="xApps Local Signing"; [[ "$(security find-identity -p codesigning)" == *"\"$cert\""* ]] || cert="-"
codesign --force --sign "$cert" "$app/Contents/Frameworks/libxAwakeUI.dylib"
codesign --force --sign "$cert" --identifier app.xawake.mac "$app"
echo "$PWD/$app"
