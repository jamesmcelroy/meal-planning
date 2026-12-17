# McElroy Family Dinners for Mac

A small native macOS app that opens the McElroy Family Dinners site
(https://jamesmcelroy.github.io/meal-planning/) in its own window, with a
native toolbar (Meal Plan / Vote / Recipes, recipe search, Switch Person),
View › Appearance, and native menus. The site itself stays the source of
everything else, so site updates show up in the app automatically.

## Install the ready-made app
1. Download **Family-Dinners-mac.zip** from the latest release:
   https://github.com/jamesmcelroy/meal-planning/releases/latest
2. Unzip it and drag **McElroy Family Dinners.app** to Applications.
3. The first time, macOS blocks it because it isn't signed with an Apple
   developer ID. Open System Settings › Privacy & Security, scroll down and
   click **Open Anyway** next to McElroy Family Dinners. You only do this once per Mac.
4. Enter the family password once; the app remembers it.

## Updates
Changes to the site show up in the app by themselves. When a new version of
the app itself comes out, the app says so when it opens. You can also choose
**McElroy Family Dinners › Check for Updates…**. Click **Download**, quit the
app, and drag the new copy into Applications to replace the old one. Then do
step 3 above again.

To publish an app update: raise `CFBundleShortVersionString` in Info.plist,
run `./build.sh`, zip the app as Family-Dinners-mac.zip, and attach it to a
GitHub release tagged `mac-app-vX.Y` (the version number). The app compares
that tag with its own version.

## Build it yourself
Needs the Xcode command-line tools (`xcode-select --install`).

    git clone https://github.com/jamesmcelroy/meal-planning.git
    cd meal-planning/mac-app
    ./build.sh

That builds the app and installs it in /Applications. It signs with a Developer ID
certificate if the Mac has one, otherwise an Apple Development certificate (free,
renew yearly in Xcode), otherwise ad-hoc. A stable certificate keeps macOS from
asking for calendar access again after each update; only Developer ID plus
notarization would also remove the "Open Anyway" step on other Macs. Rebuild only when the
files in this folder change.

## How it works with the site
Before the page loads, the app adds `in-mac-app` to `<html>`. Only then the page
hides its own header, tabs and recipe search and keeps native dropdowns, and
the app drives it through `window.FamilyDinnersApp` (setView, setSearch,
switchUser). The page reports `{view, user, search}` back through the
`familyDinners` message handler. Phones and browsers are unaffected.

To test against a local copy: build with `swiftc -D DEBUG_LOCAL ...` and launch
with `open "McElroy Family Dinners.app" --args -homeURL http://localhost:PORT/`.
