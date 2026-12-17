#!/bin/bash
# Builds the Shopping app and installs it on every iPhone plugged into this Mac
# (or on the same Wi-Fi with "Connect via network" on). Uses your free Apple
# Development team, so the app stops opening after 7 days: run this again to renew.
#
#   ./install.sh            build and install
#   TEAM=ABCDE12345 ./install.sh   pick the team if Xcode can't tell
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${TMPDIR:-/tmp}/family-shopping-build"   # outside iCloud, whose file tags break code signing

TEAM="${TEAM:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | grep -o 'teamID = [A-Z0-9]*' | head -1 | awk '{print $3}')}"
[ -n "$TEAM" ] || { echo "Couldn't find your Apple team. Open Xcode > Settings > Accounts, add your Apple Account, or run TEAM=<id> ./install.sh"; exit 1; }

xcodebuild -project Shopping.xcodeproj -scheme Shopping -configuration Debug \
  -destination generic/platform=iOS -derivedDataPath "$BUILD" \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" build | tail -5

APP="$BUILD/Build/Products/Debug-iphoneos/Shopping.app"
# iPhones that are paired with this Mac (plugged in, or on Wi-Fi after the first time)
LIST="$BUILD/devices.json"
xcrun devicectl list devices --json-output "$LIST" >/dev/null 2>&1 || true
DEVICES=$(/usr/bin/python3 -c '
import json, sys
try: d = json.load(open(sys.argv[1]))
except Exception: sys.exit()
for x in d.get("result", {}).get("devices", []):
    h = x.get("hardwareProperties", {})
    if h.get("platform") == "iOS" and h.get("reality") == "physical" and x.get("connectionProperties", {}).get("pairingState") == "paired":
        print(x["identifier"])
' "$LIST")
[ -n "$DEVICES" ] || { echo "Built $APP. No iPhone found: plug one in, unlock it and tap Trust."; exit 0; }
for d in $DEVICES; do
  echo "Installing on $d…"
  xcrun devicectl device install app --device "$d" "$APP" || echo "Couldn't install on $d (is it unlocked, with Developer Mode on?)"
done
