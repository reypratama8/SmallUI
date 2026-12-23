#!/bin/sh
# ./build.sh         builds dist/Small UI.app and dist/Small UI.dmg (Apple silicon + Intel, macOS 13+)
# ./build.sh layout  saves the install window's layout again, after changing Support/dmg.swift or the positions below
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
VOL="Install Small UI"
background() { # folder that becomes the dmg
  mkdir -p "$1/.background"
  swiftc Support/dmg.swift -o "$T/dmgbg"; "$T/dmgbg" "$T"
  tiffutil -cathidpicheck "$T/bg1.png" "$T/bg2.png" -out "$1/.background/background.tiff" 2>/dev/null
}
layout() { # Finder writes the layout into .DS_Store, which every later build copies
  # The layout records where its disk image was, so use a path that says nothing about this Mac.
  rm -rf "$T"; T=$(mktemp -d /tmp/smallui.XXXXXX)
  mkdir -p "$T/l/Small UI.app"; ln -s /Applications "$T/l/Applications"; cp "Support/Read me first.txt" "$T/l/"; background "$T/l"
  hdiutil create -quiet -volname "$VOL" -srcfolder "$T/l" -fs HFS+ -format UDRW "$T/l.dmg"
  hdiutil attach -quiet -noautoopen "$T/l.dmg"
  osascript - "$VOL" <<'S'
on run argv
  tell application "Finder" to tell disk (item 1 of argv)
    open
    set w to container window
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set pathbar visible of w to false
    set bounds of w to {200, 200, 840, 722}
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 112
    set text size of o to 13
    set background picture of o to file ".background:background.tiff"
    set position of item "Small UI.app" to {180, 205}
    set position of item "Applications" to {460, 205}
    set position of item "Read me first.txt" to {320, 365}
    -- Only seen by people who show hidden files: keep them below the window.
    repeat with n in {".background", ".DS_Store", ".fseventsd", ".Trashes"}
      try
        set position of item n to {320, 900}
      end try
    end repeat
    update without registering applications
    delay 2
    close
  end tell
end run
S
  sync; cp "/Volumes/$VOL/.DS_Store" Support/dmg.DS_Store
  hdiutil detach -quiet "/Volumes/$VOL"
}
if [ "${1:-}" = layout ]; then layout; echo "Saved Support/dmg.DS_Store"; exit; fi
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
background "$T/dmg"; cp Support/dmg.DS_Store "$T/dmg/.DS_Store"
hdiutil create -quiet -volname "$VOL" -srcfolder "$T/dmg" -fs HFS+ -format UDZO "dist/Small UI.dmg"
echo "Built dist/Small UI.dmg"
