#!/usr/bin/env bash
# Builds "Ra HQ.app" (this Mac's architecture by default). Needs a Mac with Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Ra HQ.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"

# Defaults to this Mac's architecture. For a universal app: ARCHS="arm64 x86_64" ./build.sh (needs full Xcode).
ARCHS="${ARCHS:-$(uname -m)}"
for arch in $ARCHS; do
  swiftc -O -target "$arch-apple-macos12.0" Sources/main.swift -o "build/RaHQ-$arch" \
    -framework Cocoa -framework WebKit -framework EventKit
done
lipo -create build/RaHQ-* -output "$APP/Contents/MacOS/RaHQ"
rm build/RaHQ-*

cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/. "$APP/Contents/Resources/web/"
# Keep the data in this project's data/ folder (see DATA.md); skipped for CI builds.
if [ -z "${CI:-}" ]; then
  mkdir -p data
  /usr/libexec/PlistBuddy -c "Add :RaHQDataDir string $PWD/data" "$APP/Contents/Info.plist"
fi

# App icon: icon/icon-1024.png -> AppIcon.icns
ICONSET="build/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

codesign --force --deep --sign - "$APP"
ditto -c -k --keepParent "$APP" build/RaHQ.zip
echo "Built: $APP"
