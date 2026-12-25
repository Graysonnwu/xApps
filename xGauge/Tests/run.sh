#!/bin/zsh
# 跑全部测试，约二十秒。带参数时只跑那几项：history devices sample model panel strings
set -e
cd "${0:A:h}/.."; out=$(mktemp -d); trap 'rm -rf $out; for t in model panel; do defaults delete xgauge-$t-test; rm -f ~/Library/Preferences/xgauge-$t-test.plist; done 2>/dev/null || true' EXIT
flags=(-Os -Wall -Wextra -Wno-unused-parameter -Wno-multichar -Wno-four-char-constants -fobjc-arc -mmacosx-version-min=26.0)
shared=(metric.m icon.m sample.c devices.c smc.c login.m flows.m)
for f in $shared history.m; do clang $flags -c Sources/$f -o $out/$f.o & done; wait
libs=(-framework AppKit -framework IOKit -framework SystemConfiguration)
history() { clang $flags Tests/history_test.m $out/history.m.o $libs -o $out/h && $out/h; }
devices() { clang $flags Tests/devices_test.m $out/${^shared}.o $libs -o $out/d && $out/d; }
sample() { clang $flags Tests/sample_test.c $out/${^shared}.o $libs -o $out/s && $out/s; }
strings() { python3 Tests/strings_test.py; }
swift_test() {      # 名字；偏好各用各的，跑完就删
  swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -import-objc-header Sources/panel-bridge.h Sources/{L,Model,Views,History,Processes,Pages,Settings}.swift Tests/$1_test.swift \
    $out/${^shared}.o -framework IOKit -framework SystemConfiguration -framework CoreWLAN -o $out/xgauge-$1-test && $out/xgauge-$1-test
}
model() { swift_test model; }
panel() { swift_test panel; }
all=($@); (( $#all )) || all=(history devices sample model panel strings)
for t in $all; do { $t && echo 0 || echo 1; } > $out/$t.log 2>&1 & done; wait
bad=0
for t in $all; do echo "== $t"; sed '$d' $out/$t.log; [[ $(tail -1 $out/$t.log) == 0 ]] || { bad=1; echo "!! $t 没通过"; } done
grep -h FAIL $out/*.log && bad=1
exit $bad
