#!/bin/zsh
# Builds "McElroy Family Dinners.app" (a native window around the live site) and installs it in /Applications.
set -e
cd "${0:A:h}"
# macOS icon: blue tile on Apple's macOS icon grid (icons/icon-mac-1024.png)
SRC="../icons/icon-mac-1024.png"; [ -f "$SRC" ] || SRC="../../icons/icon-mac-1024.png"
APP="McElroy Family Dinners.app"
# Build outside Documents: iCloud adds file attributes there that break code signing.
BUILD="${TMPDIR:-/tmp/}familydinners-build"
OUT="$BUILD/$APP"
rm -rf "$BUILD" && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
swiftc -O -o "$OUT/Contents/MacOS/FamilyDinners" main.swift ShoppingList.swift AnyListExport.swift -framework Cocoa -framework WebKit -framework EventKit
cp Info.plist "$OUT/Contents/Info.plist"
# App icon (macOS version of the PWA icon)
ICONSET="$BUILD/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SRC" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s*2)); sips -z $d $d "$SRC" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"
xattr -cr "$OUT"
# Sign with a stable identity when this Mac has one, so macOS keeps the
# calendar permission across updates. Developer ID (passes Gatekeeper with
# notarization) > Apple Development > ad-hoc.
IDS=$(security find-identity -v -p codesigning 2>/dev/null)
SIGN=$(echo "$IDS" | grep '"Developer ID Application' | head -1 | awk '{print $2}')
[ -z "$SIGN" ] && SIGN=$(echo "$IDS" | grep '"Apple Development' | head -1 | awk '{print $2}')
[ -z "$SIGN" ] && SIGN="-"
codesign --force --deep -s "$SIGN" "$OUT" || { xattr -cr "$OUT"; codesign --force --deep -s "$SIGN" "$OUT"; }
echo "Signed with: $([ "$SIGN" = "-" ] && echo ad-hoc || echo "$IDS" | grep "$SIGN" | sed 's/.*"\(.*\)"/\1/' | cut -d'(' -f1)"
rm -rf /Applications/"$APP"
cp -R "$OUT" /Applications/
echo "Installed: /Applications/$APP"
