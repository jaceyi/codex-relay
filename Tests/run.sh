#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun clang++ -std=c++17 -Os -fobjc-arc -c Sources/TomlBridge.mm -o "$tmp/toml.o"
xcrun swiftc -swift-version 5 -module-cache-path "$tmp/cache" -import-objc-header Sources/TomlBridge.h \
    Sources/Models.swift Sources/Settings.swift Tests/CoreTests.swift "$tmp/toml.o" -Xlinker -lc++ -o "$tmp/core-test"
python3 Tests/integration.py "$tmp/core-test"
