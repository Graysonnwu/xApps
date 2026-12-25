#!/bin/zsh
# 装到“应用程序”并在访达里启用。重装后要让访达重新载入扩展，所以会结束旧的扩展进程（访达自己不受影响）。
set -euo pipefail
cd "${0:A:h}/.."
rm -rf /Applications/xMenu.app; ditto build/xMenu.app /Applications/xMenu.app
r=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$r -u "$PWD/build/xMenu.app" 2>/dev/null || true; $r -f /Applications/xMenu.app
pluginkit -e ignore -i app.xmenu.mac.finder; sleep 0.5
pkill -f "xMenu.app/Contents/PlugIns/xMenu Finder.appex" || true
pluginkit -a "/Applications/xMenu.app/Contents/PlugIns/xMenu Finder.appex"; pluginkit -e use -i app.xmenu.mac.finder; sleep 1
pluginkit -m -v -i app.xmenu.mac.finder
