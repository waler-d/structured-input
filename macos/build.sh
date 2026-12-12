#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/macos"
app="$out/StructuredInput.app"
bin="$app/Contents/MacOS/StructuredInput"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" "$out/AppIcon.iconset" dist
plutil -lint macos/Info.plist
cp macos/Info.plist "$app/Contents/"
cp ui.html LICENSE macos/bridge.js "$resources/"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" icon.ico --out "$out/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    sips -s format png -z "$((size*2))" "$((size*2))" icon.ico --out "$out/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns -o "$resources/AppIcon.icns" "$out/AppIcon.iconset"
for arch in arm64 x86_64; do
    xcrun swiftc -parse-as-library -swift-version 5 -whole-module-optimization -O -target "$arch-apple-macos13.0" macos/*.swift -o "$out/$arch"
done
lipo -create "$out/arm64" "$out/x86_64" -output "$bin"
lipo "$bin" -verify_arch arm64 x86_64
lipo "$bin" -archs
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent --norsrc "$app" dist/StructuredInput-macOS-universal.zip
