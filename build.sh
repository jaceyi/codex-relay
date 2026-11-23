#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
app="$out/Relay.app"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$app/Contents/Helpers" "$app/Contents/MacOS" "$app/Contents/Resources" "$tmp/cache"
cp Resources/Info.plist "$app/Contents/Info.plist"
xcrun swiftc -module-cache-path "${RELAY_MODULE_CACHE:-$tmp/cache}" \
  Sources/RelayIcon.swift Tools/AppIcon/main.swift -o "$tmp/make-icon"
"$tmp/make-icon" "$tmp/Relay.iconset"
/usr/bin/iconutil -c icns "$tmp/Relay.iconset" -o "$app/Contents/Resources/Relay.icns"
sed -n '26,49p' Vendor/tomlplusplus/toml.hpp > "$app/Contents/Resources/tomlplusplus-license.txt"
# The helper has no version-stamped resources or dependency on GUI source. Its code
# requirement remains identical when only the main app changes.
keytool="$app/Contents/Helpers/RelayKeychain"
xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -Os -fobjc-arc \
  -Wno-deprecated-declarations Helper/RelayKeychain.m -framework Foundation -framework Security -o "$keytool"
codesign --force --sign - --timestamp=none --identifier studio.relayswitch.keychain "$keytool"
for arch in arm64 x86_64; do
  xcrun clang++ -arch "$arch" -mmacosx-version-min=13.0 -std=c++17 -Os -fobjc-arc -c Sources/TomlBridge.mm -o "$tmp/$arch.o"
  xcrun swiftc -target "$arch-apple-macosx13.0" -swift-version 5 -Osize -whole-module-optimization -module-cache-path "${RELAY_MODULE_CACHE:-$tmp/cache}" -import-objc-header Sources/TomlBridge.h Sources/*.swift "$tmp/$arch.o" -Xlinker -lc++ -o "$tmp/$arch"
done
xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/Contents/MacOS/RelaySwitch"
strip -x "$app/Contents/MacOS/RelaySwitch"
codesign --force --sign - --identifier studio.relayswitch.mac "$app"
codesign --verify --strict "$keytool"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
