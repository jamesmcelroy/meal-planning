import Foundation
import CoreLocation
import Observation

struct Regular: Identifiable, Hashable {
    var id: String
    var name: String
    var category: String
    var onList: Bool
    // From a scanned package (all optional)
    var brand = ""
    var size = ""
    var imageURL: String?
    var barcode: String?
    var key: String { ShoppingList.itemKey(name) }

    /// "Goya Coconut Milk, 13.5 oz", or just the name.
    var title: String {
        var t = name
        if !brand.isEmpty, !name.lowercased().hasPrefix(brand.lowercased()) { t = brand + " " + name }
        if !size.isEmpty { t += ", " + size }
        return t
    }
}

struct Store: Identifiable, Hashable {
    var id: String
    var name: String
    var latitude: Double
    var longitude: Double
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

struct AisleMap {
    var items: [String: String] = [:]     // item key -> aisle ("7", "Produce")
    var signs: [String: String] = [:]     // aisle -> what its sign says
}

/// One line on the list.
struct Entry: Identifiable, Hashable {
    var key: String
    var title: String
    var detail: String
    var regularID: String?
    var isRecipe: Bool
    var imageURL: String?
    var id: String { key }
}

struct ListSection: Identifiable {
    var title: String
    var entries: [Entry]
    var id: String { title }
}

extension ShoppingList {
    /// The key an everyday item matches on, the same as recipe lines ("Bananas" -> "banana").
    static func itemKey(_ name: String) -> String {
        parse(name)?.key ?? matchKey(name.lowercased())
    }
}

@Observable @MainActor
final class AppModel {
    static let regularCategories = ["Produce", "Dairy and eggs", "Meat and seafood", "Bakery", "Pantry", "Frozen", "Snacks and drinks", "Household", "Other"]
    /// Older regulars saved "Snacks" or "Drinks" before they were combined.
    static func category(_ c: String) -> String {
        if c == "Snacks" || c == "Drinks" { return "Snacks and drinks" }
        return regularCategories.contains(c) ? c : "Other"
    }
    static let defaultShelves = ["Pantry shelf", "Spice cabinet", "Fridge door", "Freezer"]

    let auth = FamilyAuth()
    var db: Firestore { Firestore(auth: auth) }
    private let loader = RecipeLoader()
    let location = LocationService()

    var signedIn = false
    var loaded = false
    var errorMessage: String?

    // Shared with the family (Firestore)
    var dinners: [Dinner] = []
    var skipped: Set<String> = []              // dinners left off the list, by date
    var bought: [String: String] = [:]         // item key -> when it was checked off
    var staplesOn: Set<String> = []            // pantry items put on this list
    var sent: [String: String] = [:]           // item key -> when it went to AnyList
    var pantry: [String: String] = [:]         // usually have: item key -> name (shared with the Mac app)
    var always: Set<String> = []               // staples kept on the list every time (shared with the Mac app)
    var shelves: [String] = AppModel.defaultShelves   // shelves in the house, in order (shopping/pantry shelves)
    var shelfOf: [String: String] = [:]        // pantry item key -> shelf (shopping/pantry shelf)
    var regulars: [Regular] = []
    var stores: [Store] = []
    var aisles: [String: AisleMap] = [:]

    // This phone only
    var chosenStoreID: String? = UserDefaults.standard.string(forKey: "chosenStore") {
        didSet { UserDefaults.standard.set(chosenStoreID, forKey: "chosenStore") }
    }

    // MARK: Loading

    func start() async {
        signedIn = await auth.isSignedIn
        if signedIn { await refresh() }
    }

    func signIn(password: String) async {
        do {
            try await auth.signIn(password: password)
            signedIn = true
            errorMessage = nil
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        await auth.signOut()
        signedIn = false
    }

    func refresh() async {
        do {
            let db = self.db
            async let docs = db.batchGet(["shopping/state", "shopping/pantry"])
            async let regs = db.list("regulars")
            async let sts = db.list("stores")
            async let ais = db.list("aisles")
            async let week = loader.weekDinners(db)
            let d = try await docs
            let state = d["shopping/state"] ?? [:]
            bought = state["bought"] as? [String: String] ?? [:]
            staplesOn = Set((state["staplesOn"] as? [String: Any] ?? [:]).keys)
            skipped = Set((state["skip"] as? [String: Any] ?? [:]).keys)
            sent = state["sent"] as? [String: String] ?? [:]
            let p = d["shopping/pantry"] ?? [:]
            pantry = p["items"] as? [String: String] ?? [:]
            always = Set(p["always"] as? [String] ?? [])
            if let sh = p["shelves"] as? [String], !sh.isEmpty { shelves = sh }
            shelfOf = p["shelf"] as? [String: String] ?? [:]
            let regDocs = try await regs
            regulars = regDocs.map {
                let f = $0.fields
                return Regular(id: $0.id, name: f["name"] as? String ?? "", category: AppModel.category(f["category"] as? String ?? "Other"),
                               onList: f["onList"] as? Bool ?? false, brand: f["brand"] as? String ?? "",
                               size: f["size"] as? String ?? "", imageURL: f["imageURL"] as? String, barcode: f["barcode"] as? String)
            }.filter { !$0.name.isEmpty }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let storeDocs = try await sts
            stores = storeDocs.compactMap { s in
                guard let lat = s.fields["latitude"] as? Double, let lon = s.fields["longitude"] as? Double else { return nil }
                return Store(id: s.id, name: s.fields["name"] as? String ?? s.id, latitude: lat, longitude: lon)
            }.sorted { $0.name < $1.name }
            if storeDocs.isEmpty { await seedStores() }
            var a: [String: AisleMap] = [:]
            for doc in try await ais {
                a[doc.id] = AisleMap(items: doc.fields["items"] as? [String: String] ?? [:],
                                     signs: doc.fields["signs"] as? [String: String] ?? [:])
            }
            aisles = a
            dinners = try await week
            loaded = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            if !(await auth.isSignedIn) { signedIn = false }
        }
    }

    /// The family's stores, added the first time anyone opens the app.
    private func seedStores() async {
        let seed = [
            Store(id: "hannaford-nashua", name: "Hannaford Nashua", latitude: 42.760638, longitude: -71.4987136),
            Store(id: "shaws-merrimack", name: "Shaw's Merrimack", latitude: 42.88173914, longitude: -71.48096826),
            Store(id: "shaws-milford", name: "Shaw's Milford", latitude: 42.82508524, longitude: -71.62509263),
        ]
        stores = seed
        await save(seed.map(storeWrite))
    }

    private func storeWrite(_ s: Store) -> FSWrite {
        .update("stores/" + s.id, [(["name"], s.name), (["latitude"], s.latitude), (["longitude"], s.longitude)])
    }

    private func save(_ writes: [FSWrite]) async {
        do { try await db.commit(writes) } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Which store

    var nearbyStore: Store? {
        guard let here = location.current else { return nil }
        return stores.filter { $0.location.distance(from: here) < 350 }
            .min { $0.location.distance(from: here) < $1.location.distance(from: here) }
    }
    var currentStore: Store? {
        if let id = chosenStoreID, let s = stores.first(where: { $0.id == id }) { return s }
        return nearbyStore
    }

    // MARK: The list

    /// Ingredients for the week's dinners, with the same pantry rules as the Mac Shopping tab.
    var recipeItems: [ShoppingItem] {
        let items = ShoppingList.build(dinners.filter { !skipped.contains($0.dateKey) }.map(\.recipe))
        for i in items {
            if pantry[i.key] != nil { i.isStaple = true }
            if always.contains(i.key) { i.isStaple = false }
        }
        return items
    }

    func isBought(_ key: String) -> Bool {
        guard let s = bought[key], let d = ISO8601DateFormatter().date(from: s) else { return false }
        return d.timeIntervalSinceNow > -10 * 86400    // a week-and-a-bit; older checks are a past trip
    }

    var toBuy: [Entry] {
        var out: [Entry] = []
        var index: [String: Int] = [:]
        for i in recipeItems where !i.isStaple || staplesOn.contains(i.key) {
            index[i.key] = out.count
            out.append(Entry(key: i.key, title: i.title, detail: i.detail, regularID: nil, isRecipe: true))
        }
        for r in regulars where r.onList {
            if let n = index[r.key] {
                out[n].regularID = r.id
                out[n].imageURL = r.imageURL
                if !r.brand.isEmpty || !r.size.isEmpty { out[n].title = r.title }
                out[n].detail += out[n].detail.isEmpty ? "Regular" : " · Regular"
            } else {
                index[r.key] = out.count
                out.append(Entry(key: r.key, title: r.title, detail: "Regular", regularID: r.id, isRecipe: false, imageURL: r.imageURL))
            }
        }
        // Usually-have items put on this list (from a shelf check or Need It) that no dinner needs this week.
        for key in staplesOn where index[key] == nil {
            guard let name = pantry[key] else { continue }
            index[key] = out.count
            out.append(Entry(key: key, title: name, detail: "From the pantry", regularID: nil, isRecipe: false))
        }
        return out
    }

    var pantryEntries: [Entry] {
        recipeItems.filter { $0.isStaple && !staplesOn.contains($0.key) }
            .map { Entry(key: $0.key, title: $0.title, detail: $0.detail, regularID: nil, isRecipe: true) }
    }

    var remainingCount: Int { toBuy.filter { !isBought($0.key) }.count }

    /// Grouped by kind of food (Produce, Dairy and eggs…). At a store, the groups follow the
    /// store's walking order, each item shows its aisle, and the header shows the aisles it spans:
    /// "Produce · Aisle 1", "Pantry · Aisles 5 to 8", "Meat and seafood · Back wall".
    var sections: [ListSection] {
        let items = toBuy
        let map = currentStore.flatMap { aisles[$0.id] }
        let groups = Dictionary(grouping: items) { e in
            e.regularID.flatMap { id in regulars.first { $0.id == id }?.category } ?? ShoppingCategory.of(e.key)
        }
        func order(_ e: Entry) -> Double { Self.aisleOrder(map?.items[e.key]) }
        var out: [(ListSection, Double)] = []
        for (cat, entries) in groups {
            let sorted = entries.sorted { (order($0), $0.title) < (order($1), $1.title) }
            var title = cat
            if map != nil {
                let known = sorted.compactMap { map?.items[$0.key] }
                let unique = known.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                if unique.count == 1 { title += " · " + Self.aisleName(unique[0]) }
                else if let first = unique.first, let last = unique.last {
                    let bothNumbers = first.first?.isNumber == true && last.first?.isNumber == true
                    title += bothNumbers ? " · Aisles \(first) to \(last)" : " · " + Self.aisleName(first) + " to " + Self.aisleName(last)
                }
            }
            let rank = map == nil ? Double(AppModel.regularCategories.firstIndex(of: cat) ?? 99)
                                  : (sorted.map(order).min() ?? 10_000)
            out.append((ListSection(title: title, entries: sorted), rank))
        }
        return out.sorted { ($0.1, $0.0.title) < ($1.1, $1.0.title) }.map(\.0)
    }

    static func aisleName(_ a: String) -> String { a.first?.isNumber == true ? "Aisle " + a : a }

    func aisle(of key: String) -> String? { currentStore.flatMap { aisles[$0.id]?.items[key] } }

    static let departments = ["Produce", "Bakery", "Deli", "Meat and seafood", "Back wall", "Dairy", "Frozen"]

    /// Produce and the front-of-store counters first, numbered aisles in order, then dairy and frozen.
    static func aisleOrder(_ aisle: String?) -> Double {
        guard let a = aisle?.trimmingCharacters(in: .whitespaces), !a.isEmpty else { return 10_000 }
        if let m = a.firstMatch(of: #/^(\d+)\s*([A-Za-z]?)$/#) {
            let letter = String(m.2).lowercased().unicodeScalars.first.map { Double($0.value - 96) / 100 } ?? 0
            return 100 + (Double(m.1) ?? 0) + letter
        }
        switch a.lowercased() {
        case "produce": return 1
        case "bakery": return 2
        case "deli": return 3
        case "meat and seafood", "meat", "seafood": return 4
        case "back wall": return 800
        case "dairy": return 900
        case "frozen": return 910
        default: return 950
        }
    }
    static func aisleTitle(_ aisle: String?, sign: String?) -> String {
        guard let a = aisle, !a.isEmpty else { return "No aisle yet at this store" }
        let name = a.first?.isNumber == true ? "Aisle " + a : a
        if let sign, !sign.isEmpty { return name + " · " + sign }
        return name
    }

    // MARK: Changes (shown at once, then saved)

    private var now: String { ISO8601DateFormatter().string(from: Date()) }

    func toggleBought(_ e: Entry) {
        let on = !isBought(e.key)
        bought[e.key] = on ? now : nil
        Task { await save([.update("shopping/state", [(["bought", e.key], on ? now : nil)])]) }
    }

    /// "We have it": the Mac app's uncheck. Recipe items are remembered as usually on hand.
    func haveIt(_ e: Entry) {
        var writes: [FSWrite] = []
        if let id = e.regularID, var r = regulars.first(where: { $0.id == id }) {
            r.onList = false
            replace(r)
            writes.append(.update("regulars/" + id, [(["onList"], false)]))
        }
        if e.isRecipe {
            if staplesOn.contains(e.key) {
                staplesOn.remove(e.key)
                writes.append(.update("shopping/state", [(["staplesOn", e.key], nil)]))
            } else {
                let name = ShoppingList.capitalized(e.title)
                let item = recipeItems.first { $0.key == e.key }
                pantry[e.key] = item.map { ShoppingList.capitalized(ShoppingList.pickName($0.names, plural: false, key: e.key)) } ?? name
                always.remove(e.key)
                writes.append(.update("shopping/pantry", [(["items", e.key], pantry[e.key])]))
                writes.append(.array("shopping/pantry", "always", remove: [e.key]))
            }
        }
        Task { await save(writes) }
    }

    /// From the Pantry section: put it on this list. A learned item goes back to being a normal item.
    func needIt(_ e: Entry) {
        if pantry[e.key] != nil {
            pantry[e.key] = nil
            Task { await save([.update("shopping/pantry", [(["items", e.key], nil)])]) }
        } else {
            staplesOn.insert(e.key)
            Task { await save([.update("shopping/state", [(["staplesOn", e.key], true)])]) }
        }
    }

    /// From a shelf check: put a usually-have item on this list without forgetting that you usually have it.
    func addFromPantry(_ keys: [String]) {
        var changes: [([String], Any?)] = []
        for k in keys { staplesOn.insert(k); bought[k] = nil; changes.append((["staplesOn", k], true)); changes.append((["bought", k], nil)) }
        Task { await save([.update("shopping/state", changes)]) }
    }

    // MARK: Shelves (where pantry items live in the house)

    /// Everything kept on hand: learned items and always-on-the-list staples, by name.
    var pantryItems: [(key: String, name: String)] {
        var out = pantry.map { (key: $0.key, name: $0.value) }
        for k in always where pantry[k] == nil { out.append((key: k, name: ShoppingList.capitalized(k))) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    func items(onShelf shelf: String?) -> [(key: String, name: String)] {
        pantryItems.filter { item in
            let s = shelfOf[item.key]
            return shelf == nil ? (s == nil || !shelves.contains(s!)) : s == shelf
        }
    }
    func move(_ key: String, toShelf shelf: String?) {
        shelfOf[key] = shelf
        Task { await save([.update("shopping/pantry", [(["shelf", key], shelf)])]) }
    }
    func addShelf(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !shelves.contains(n) else { return }
        shelves.append(n)
        Task { await save([.update("shopping/pantry", [(["shelves"], shelves)])]) }
    }
    func deleteShelf(_ name: String) {
        shelves.removeAll { $0 == name }
        var changes: [([String], Any?)] = [(["shelves"], shelves)]
        for (k, s) in shelfOf where s == name { shelfOf[k] = nil; changes.append((["shelf", k], nil)) }
        Task { await save([.update("shopping/pantry", changes)]) }
    }

    /// A built-in staple the family wants on every list (the Mac's "Always Put on the List").
    func alwaysOnList(_ e: Entry) {
        always.insert(e.key)
        pantry[e.key] = nil
        Task { await save([.array("shopping/pantry", "always", add: [e.key]), .update("shopping/pantry", [(["items", e.key], nil)])]) }
    }

    /// Manage Pantry (the Mac's sheet): take an item out of Usually Have, so it goes on the list by default again.
    func removeFromPantry(_ key: String) {
        pantry[key] = nil
        Task { await save([.update("shopping/pantry", [(["items", key], nil)])]) }
    }

    /// Manage Pantry: a staple no longer kept on every list goes back to the Pantry section.
    func removeFromAlways(_ key: String) {
        always.remove(key)
        Task { await save([.array("shopping/pantry", "always", remove: [key])]) }
    }

    func setSkipped(_ d: Dinner, _ skip: Bool) {
        if skip { skipped.insert(d.dateKey) } else { skipped.remove(d.dateKey) }
        Task { await save([.update("shopping/state", [(["skip", d.dateKey], skip ? true : nil)])]) }
    }

    /// Done shopping: regulars you bought come off the list until you need them again.
    func clearBought() {
        var writes: [FSWrite] = []
        for e in toBuy where isBought(e.key) {
            if let id = e.regularID, var r = regulars.first(where: { $0.id == id }) {
                r.onList = false; replace(r)
                writes.append(.update("regulars/" + id, [(["onList"], false)]))
            }
            if !e.isRecipe {
                bought[e.key] = nil
                writes.append(.update("shopping/state", [(["bought", e.key], nil)]))
                if staplesOn.contains(e.key) {
                    staplesOn.remove(e.key)
                    writes.append(.update("shopping/state", [(["staplesOn", e.key], nil)]))
                }
            }
        }
        Task { await save(writes) }
    }

    // MARK: Regulars

    private func replace(_ r: Regular) {
        if let n = regulars.firstIndex(where: { $0.id == r.id }) { regulars[n] = r }
    }

    func setOnList(_ r: Regular, _ on: Bool) {
        var r = r; r.onList = on; replace(r)
        if on { bought[r.key] = nil }
        var writes: [FSWrite] = [.update("regulars/" + r.id, [(["onList"], on)])]
        if on { writes.append(.update("shopping/state", [(["bought", r.key], nil)])) }
        Task { await save(writes) }
    }

    func addRegular(name: String, category: String, onList: Bool) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let r = Regular(id: UUID().uuidString, name: clean, category: category, onList: onList)
        regulars.append(r)
        regulars.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        Task { await save([.update("regulars/" + r.id, [(["name"], r.name), (["category"], r.category), (["onList"], onList), (["addedAt"], now)])]) }
    }

    /// A scanned package: saved as a regular with its brand, size and picture, and put on the list.
    func addProduct(_ p: Product, category: String) {
        let name = p.name.trimmingCharacters(in: .whitespaces).isEmpty ? p.brand : p.name
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var r = regulars.first { ($0.barcode != nil && $0.barcode == p.barcode) }
            ?? Regular(id: UUID().uuidString, name: name, category: category, onList: true)
        r.name = name; r.brand = p.brand; r.size = p.size; r.imageURL = p.imageURL; r.barcode = p.barcode; r.onList = true
        regulars.removeAll { $0.id == r.id }
        regulars.append(r)
        regulars.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        bought[r.key] = nil
        Task { await save([
            .update("regulars/" + r.id, [(["name"], r.name), (["category"], r.category), (["onList"], true),
                                          (["brand"], r.brand), (["size"], r.size), (["imageURL"], r.imageURL),
                                          (["barcode"], r.barcode), (["addedAt"], now)]),
            .update("shopping/state", [(["bought", r.key], nil)]),
        ]) }
    }

    func deleteRegular(_ r: Regular) {
        regulars.removeAll { $0.id == r.id }
        Task { await save([.delete("regulars/" + r.id)]) }
    }

    // MARK: Aisles and stores

    func setAisle(key: String, store: Store, aisle: String, sign: String) {
        let a = aisle.trimmingCharacters(in: .whitespaces), s = sign.trimmingCharacters(in: .whitespaces)
        var map = aisles[store.id] ?? AisleMap()
        map.items[key] = a.isEmpty ? nil : a
        var changes: [([String], Any?)] = [(["items", key], a.isEmpty ? nil : a)]
        if !a.isEmpty, !s.isEmpty { map.signs[a] = s; changes.append((["signs", a], s)) }
        aisles[store.id] = map
        Task { await save([.update("aisles/" + store.id, changes)]) }
    }

    func addStore(name: String, at here: CLLocation) {
        let base = name.lowercased().replacing(#/[^a-z0-9]+/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var id = base.isEmpty ? "store" : base
        while stores.contains(where: { $0.id == id }) { id += "-2" }
        let s = Store(id: id, name: name, latitude: here.coordinate.latitude, longitude: here.coordinate.longitude)
        stores.append(s); stores.sort { $0.name < $1.name }
        Task { await save([storeWrite(s)]) }
    }

    func deleteStore(_ s: Store) {
        stores.removeAll { $0.id == s.id }
        if chosenStoreID == s.id { chosenStoreID = nil }
        Task { await save([.delete("stores/" + s.id)]) }
    }

    // MARK: AnyList

    func markSent(_ keys: [String]) {
        let t = now
        for k in keys { sent[k] = t }
        Task { await save([.update("shopping/state", keys.map { (["sent", $0], t as Any?) })]) }
    }
}

/// Which part of the store an item is usually in, from its name, for items that aren't regulars.
enum ShoppingCategory {
    static let words: [(String, [String])] = [
        ("Produce", ["lemon", "lime", "orange", "apple", "banana", "berr", "grape", "onion", "garlic", "shallot", "potato", "carrot",
                     "celery", "pepper", "tomato", "lettuce", "spinach", "kale", "cabbage", "broccoli", "cauliflower", "zucchini",
                     "squash", "cucumber", "mushroom", "avocado", "cilantro", "parsley", "basil", "thyme", "rosemary", "dill",
                     "mint", "ginger", "scallion", "green onion", "corn", "pea", "bean sprout", "asparagus", "brussel", "leek",
                     "jalapeno", "jalapeño", "eggplant", "mango", "pineapple", "peach", "pear", "rhubarb", "herb", "arugula", "slaw"]),
        ("Meat and seafood", ["chicken", "beef", "pork", "steak", "sausage", "bacon", "ham", "turkey", "lamb", "shrimp", "salmon",
                              "cod", "tilapia", "fish", "scallop", "crab", "mussel", "clam", "tuna", "chorizo", "kielbasa", "prosciutto",
                              "ground", "brisket", "rib", "halibut", "mahi"]),
        ("Dairy and eggs", ["milk", "cream", "butter", "cheese", "egg", "yogurt", "parmesan", "mozzarella", "cheddar", "feta",
                            "ricotta", "sour cream", "half-and-half", "buttermilk"]),
        ("Bakery", ["bread", "bun", "roll", "tortilla", "pita", "bagel", "baguette", "naan", "croissant"]),
        ("Frozen", ["frozen", "ice cream"]),
        ("Snacks and drinks", ["chip", "cracker", "cookie", "juice", "soda", "wine", "beer", "coffee", "tea", "seltzer"]),
        ("Household", ["paper towel", "foil", "plastic wrap", "soap", "detergent", "trash bag", "napkin"]),
    ]
    static func of(_ key: String) -> String {
        let k = " " + key.lowercased() + " "
        // "chicken broth" and "cream of mushroom soup" are pantry items, not meat or produce.
        if ["broth", "stock", "soup", "sauce", "paste", "canned", "can ", "dried", "powder", "flour", "sugar", "rice", "pasta",
            "noodle", "oil", "vinegar", "spice", "seasoning", "caper", "olive", "cumin", "paprika", "cinnamon", "oregano",
            "salt", "black pepper", "flake", "nutmeg", "extract", "baking", "honey", "syrup", "mustard", "ketchup", "mayo",
            "soy", " bean", "chickpea", "lentil", " oat", "cornstarch", "breadcrumb", "crumb", "panko", "coconut milk", "peanut"].contains(where: { k.contains($0) }) { return "Pantry" }
        for (cat, list) in words where list.contains(where: { k.contains($0) }) { return cat }
        return "Pantry"
    }
}
