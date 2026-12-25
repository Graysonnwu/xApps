#!/bin/zsh
# 构建 build/xMenu.app。只需要 Command Line Tools，和 Homebrew 的 sevenzip（会打包进 App）。
set -euo pipefail
cd "${0:A:h}/.."
app="build/xMenu.app"; ext="$app/Contents/PlugIns/xMenu Finder.appex"
rm -rf "$app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$ext/Contents/MacOS"
flags=(-Osize -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library)
swiftc $flags -module-name xMenu Sources/Shared/*.swift Sources/App/*.swift -o "$app/Contents/MacOS/xMenu" & one=$!
# 扩展没有自己的入口，由系统的 NSExtensionMain 启动
swiftc $flags -module-name xMenuFinder -application-extension -Xlinker -e -Xlinker _NSExtensionMain Sources/Shared/*.swift Sources/Extension/*.swift -o "$ext/Contents/MacOS/xMenu Finder" & two=$!
wait $one; wait $two
strip -x "$app/Contents/MacOS/xMenu" "$ext/Contents/MacOS/xMenu Finder"
if [[ ! -f Resources/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
mkdir -p "$ext/Contents/Resources"; cp -R Resources/*.lproj "$ext/Contents/Resources/"
python3 scripts/templates.py "$app/Contents/Resources/Templates"
whence -p 7zz >/dev/null || { echo "缺少 7zz，先运行：brew install sevenzip" >&2; exit 1; }
sevenzip="${$(whence -p 7zz):A}"
cp "$sevenzip" "$app/Contents/Resources/7zz"; chmod 755 "$app/Contents/Resources/7zz"
cp "Resources/7-Zip License.txt" "$app/Contents/Resources/"          # 带着 7zz 分发就得附上它的许可
cp Resources/Info.plist "$app/Contents/Info.plist"; cp Resources/Extension.plist "$ext/Contents/Info.plist"
# 钥匙串里有这张自签证书就用它，重装后系统还认得，不用重新给权限；没有就临时签名
cert="xApps Local Signing"; [[ "$(security find-identity -p codesigning)" == *"\"$cert\""* ]] || cert="-"
codesign --force --sign "$cert" "$app/Contents/Resources/7zz"
codesign --force --sign "$cert" --identifier app.xmenu.mac.finder --entitlements Resources/Extension.entitlements "$ext"
codesign --force --sign "$cert" --identifier app.xmenu.mac "$app"
echo "$PWD/$app"
