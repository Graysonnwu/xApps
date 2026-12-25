#!/bin/zsh
set -e
cd "${0:A:h}/.."; out=$(mktemp -d)
clang -Os -Wno-multichar -Wno-four-char-constants -c Sources/sample.c -o $out/s.o; clang -Os -fobjc-arc -c Sources/login.m -o $out/l.o; clang -Os -fobjc-arc -c Sources/icon.m -o $out/i.o
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -import-objc-header Sources/panel-bridge.h Sources/{L,Model,Views}.swift Tests/model_test.swift $out/{s,l,i}.o -framework IOKit -o $out/t
$out/t
