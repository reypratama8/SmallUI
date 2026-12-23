#!/bin/sh
# ./build.sh         builds dist/Small UI.app and dist/Small UI.dmg (Apple silicon + Intel, macOS 13+)
# ./build.sh test    checks the display logic on the connected monitor
set -eu
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SDK=$(xcrun --show-sdk-path)
compile() { # arch output main.swift
  clang -c -fobjc-arc -Wall -O2 -isysroot "$SDK" -target "$1-apple-macos13.0" Sources/VirtualDisplay.m -o "$T/vd-$1.o"
  extra=""; [ "$3" = Sources/main.swift ] && extra=Sources/AppDelegate.swift
  swiftc -O -swift-version 5 -sdk "$SDK" -target "$1-apple-macos13.0" -import-objc-header Sources/VirtualDisplay.h \
    Sources/CursorSmoother.swift Sources/StatusPanel.swift Sources/WindowMemory.swift Sources/DisplayController.swift Sources/PanelView.swift Sources/Vault.swift $extra "$3" "$T/vd-$1.o" -o "$2"
}
if [ "${1:-}" = test ]; then
  compile "$(uname -m)" "$T/smallui-test" Tests/main.swift
  swiftc -O -swift-version 5 -sdk "$SDK" Tests/windows.swift -o "$T/suwindows"
  mkdir -p dist; SU_WINDOWS="$T/suwindows" "$T/smallui-test" dist; exit
fi
APP="dist/Small UI.app"
rm -rf "$APP" "dist/Small UI.dmg"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$T/AppIcon.iconset" "$T/dmg"
compile arm64 "$T/arm64" Sources/main.swift
compile x86_64 "$T/x86_64" Sources/main.swift
lipo -create "$T/arm64" "$T/x86_64" -output "$APP/Contents/MacOS/SmallUI"
cp Support/Info.plist "$APP/Contents/"
swiftc Support/icon.swift -o "$T/icon"; "$T/icon" "$T/AppIcon.iconset"
iconutil -c icns "$T/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
# "-" signs locally. With a Developer ID certificate, set SIGN_ID and notarize the dmg.
codesign --force --options runtime --sign "${SIGN_ID:--}" "$APP"
codesign --verify --strict "$APP"
cp "Support/Read me first.txt" "$T/dmg/"; cp -R "$APP" "$T/dmg/"; ln -s /Applications "$T/dmg/Applications"
hdiutil create -quiet -volname "Small UI" -srcfolder "$T/dmg" -format UDZO "dist/Small UI.dmg"
echo "Built dist/Small UI.dmg"
