#!/bin/zsh
# Builds "Family Dinners.app" (a native window around the live site) and installs it in ~/Applications.
set -e
cd "${0:A:h}"
# macOS icon: blue tile on Apple's macOS icon grid (icons/icon-mac-1024.png)
SRC="../icons/icon-mac-1024.png"; [ -f "$SRC" ] || SRC="../../icons/icon-mac-1024.png"
OUT="build/Family Dinners.app"
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
swiftc -O -o "$OUT/Contents/MacOS/FamilyDinners" main.swift -framework Cocoa -framework WebKit
cp Info.plist "$OUT/Contents/Info.plist"
# App icon (macOS version of the PWA icon)
ICONSET=build/AppIcon.iconset; mkdir -p $ICONSET
for s in 16 32 128 256 512; do
  sips -z $s $s "$SRC" --out $ICONSET/icon_${s}x${s}.png >/dev/null
  d=$((s*2)); sips -z $d $d "$SRC" --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o "$OUT/Contents/Resources/AppIcon.icns"
xattr -cr "$OUT"
codesign --force --deep -s - "$OUT"
mkdir -p ~/Applications
rm -rf ~/Applications/"Family Dinners.app"
cp -R "$OUT" ~/Applications/
echo "Installed: ~/Applications/Family Dinners.app"
