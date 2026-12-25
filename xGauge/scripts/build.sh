#!/bin/zsh
# 构建 build/xGauge.app。只需要 Command Line Tools。
set -euo pipefail
cd "${0:A:h}/.."
app="build/xGauge.app"
rm -rf "$app"
mkdir -p "$app/Contents/"{MacOS,Frameworks,Resources} build/obj
flags=(-Os -Wall -Wextra -Wno-unused-parameter -Wno-four-char-constants -Wno-multichar -fobjc-arc -mmacosx-version-min=26.0)
jobs=()
shared=(metric.m icon.m sample.c devices.c smc.c login.m)      # 后台和面板都要
for f in $shared flows.m history.m agent.m main.m; do clang $flags -c "Sources/$f" -o "build/obj/$f.o" & jobs+=($!); done
for job in $jobs; do wait $job; done
clang -mmacosx-version-min=26.0 build/obj/{main.m,agent.m,history.m}.o build/obj/${^shared}.o -framework AppKit -framework IOKit -o "$app/Contents/MacOS/xGauge"
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -emit-library -module-name xGaugePanel -import-objc-header Sources/panel-bridge.h \
  Sources/*.swift build/obj/flows.m.o build/obj/${^shared}.o -framework IOKit -framework SystemConfiguration -framework CoreWLAN -o "$app/Contents/Frameworks/libxGaugePanel.dylib"
find "$app/Contents/Frameworks" -type f ! -name "*.dylib" -delete
strip -x "$app/Contents/MacOS/xGauge" "$app/Contents/Frameworks/libxGaugePanel.dylib"
if [[ ! -f Resources/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
# 钥匙串里有这张自签证书就用它，重装后系统还认得，不用重新给权限；没有就临时签名
cert="xApps Local Signing"; [[ "$(security find-identity -p codesigning)" == *"\"$cert\""* ]] || cert="-"
codesign --force --sign "$cert" "$app/Contents/Frameworks/libxGaugePanel.dylib"
codesign --force --sign "$cert" --identifier app.xgauge.mac "$app"
echo "$PWD/$app"
