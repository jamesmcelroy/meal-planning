# Shopping (iPhone)

A native SwiftUI iPhone app for the family shopping list. It shares data with
McElroy Family Dinners (the website and the Mac app) through the same Firebase
project and family sign-in.

## What it does

| Tab | What's there |
|---|---|
| List | Ingredients for the dinners planned in the next 7 days, plus the regulars you checked. Sorted by aisle when you're at a store. Pantry staples and items you usually have sit in a Pantry section, using the Mac Shopping tab's rules (`../mac-app/ShoppingList.swift`, compiled into this app). |
| Regulars | Everyday items by category. Check one to put it on the list. Scan a package's barcode to add it with its brand, size and picture. |
| Stores | Hannaford Nashua, Shaw's Merrimack and Shaw's Milford to start. Location (while the app is open) picks the store; you can pick by hand. |

- **Set Aisle**: type the aisle, pick a department, or photograph the aisle sign. The sign is read on the phone with Apple's text recognition.
- **Scan a Pantry Item**: photograph the barcode. Only the number is looked up, in Open Food Facts (free, CC BY-SA) and then UPCitemdb (free, 100 a day). With no match, the label is read on the phone.
- **Send to AnyList**: adds unsent items to the Reminders list AnyList imports from, like the Mac app.

## Data (Firestore, family account only; rules in `../firestore.rules`)

| Path | Holds |
|---|---|
| `shopping/state` | `bought`, `staplesOn`, `skip` (dinners left off), `sent` |
| `shopping/pantry` | `items` (usually have), `always` (staples kept on the list); shared with the Mac app |
| `regulars/{id}` | name, category, onList, and brand, size, imageURL, barcode for scanned items |
| `stores/{id}` | name, latitude, longitude |
| `aisles/{storeId}` | `items` (item key to aisle), `signs` (aisle to sign text) |

The app uses Firebase's REST APIs directly, so there are no packages to download.

## Installing (free Apple Development account)

1. Each iPhone, once: plug it into the Mac, tap Trust, then turn on Settings > Privacy & Security > Developer Mode and restart.
2. On the Mac: `./install.sh`. It builds and installs on every paired iPhone.
3. Each iPhone, first install only: Settings > General > VPN & Device Management > your Apple Development profile > Trust.

A free account's apps stop opening after 7 days. Run `./install.sh` again to renew. The limit is 3 iPhones.
