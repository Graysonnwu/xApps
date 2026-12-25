#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."; mkdir -p build
clang -Os -Wall -Wextra -mmacosx-version-min=26.0 -c Sources/Core/walk.c -o build/walk-test.o
swiftc -swift-version 5 -target arm64-apple-macos26.0 -import-objc-header Sources/Core/bridge.h Sources/Core/*.swift Tests/main.swift build/walk-test.o -o build/tests
home=$(mktemp -d /private/tmp/xspace-test-XXXXXX); trap 'chmod -R u+rwx "$home"; rm -rf "$home"' EXIT
hdiutil create -size 20m -fs APFS -volname xspacetest "$home/../$(basename $home).dmg" -quiet; trap 'chmod -R u+rwx "$home"; rm -rf "$home" "$home.dmg"' EXIT
XSPACE_IMAGE="$home.dmg" XSPACE_HOME="$home" XSPACE_STORE="$home/store" ./build/tests
clang -Os -Wall -Wextra Tests/race.c build/walk-test.o -o build/race && ./build/race "$home"
