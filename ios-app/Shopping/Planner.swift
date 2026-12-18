import Foundation
import Observation

// The meal planner half of the app: Meal Plan, Vote, Recipes, ratings and
// People. It reads and writes the same Firestore documents as the website and
// the Mac app, so a change on any of them shows up on the others.

// MARK: - Households

struct HouseholdInfo {
    let id: String
    let title: String
    let path: String              // "" for the family, "households/gmp/" for GMP
    let defaultMembers: [String]
    let defaultSetters: [String]
    let owner: String

    static let family = HouseholdInfo(id: "family", title: "Family Dinners", path: "", defaultMembers: ["James", "Roisin", "Colbie", "Bryce", "Gage"], defaultSetters: ["James"], owner: "James")
    static let others = [
        HouseholdInfo(id: "gmp", title: "GMP", path: "households/gmp/", defaultMembers: ["Gage", "Wald", "Meghan"], defaultSetters: ["Gage"], owner: "Gage"),
        HouseholdInfo(id: "bmp", title: "BMP", path: "households/bmp/", defaultMembers: ["Bryce", "Sydney"], defaultSetters: ["Bryce", "Sydney"], owner: "Bryce"),
    ]
}

struct People: Equatable {
    var members: [String]
    var menuSetters: [String]
}

// MARK: - Days (US Eastern, like the website)

enum Day {
    static let tz = TimeZone(identifier: "America/New_York")!
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }
    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.timeZone = tz
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    static func key(_ d: Date = Date()) -> String { keyFormatter.string(from: d) }
    static var today: String { key() }

    /// Noon Eastern on that day.
    static func date(_ key: String) -> Date? {
        guard let d = keyFormatter.date(from: key) else { return nil }
        return calendar.date(byAdding: .hour, value: 12, to: d)
    }
    static func add(_ key: String, _ days: Int) -> String {
        guard let d = date(key), let n = calendar.date(byAdding: .day, value: days, to: d) else { return key }
        return Self.key(n)
    }
    /// "Thu, Dec 17"
    static func short(_ key: String) -> String {
        guard let d = date(key) else { return key }
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE, MMM d"
        return f.string(from: d)
    }
    /// "Today", "Tomorrow" or "Thu, Dec 17"
    static func label(_ key: String) -> String {
        if key == today { return "Today" }
        if key == add(today, 1) { return "Tomorrow" }
        return short(key)
    }
    /// The website's week key ("2026-W51"), Monday start, in this phone's time zone.
    static func weekKey(_ now: Date = Date()) -> String {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let wd = cal.component(.weekday, from: start)          // Sunday 1 ... Saturday 7
        let day = wd == 1 ? 7 : wd - 1                          // Monday 1 ... Sunday 7
        let monday = cal.date(byAdding: .day, value: 1 - day, to: start)!
        let year = cal.component(.year, from: monday)
        let yearStart = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let days = monday.timeIntervalSince(yearStart) / 86400
        let week = Int(((days + 1) / 7).rounded(.up))
        return String(format: "%d-W%02d", year, week)
    }
    /// The Monday of this week ("Week of Dec 15" on Vote, matching the week key).
    static func mondayKey(_ now: Date = Date()) -> String {
        let cal = calendar
        let wd = cal.component(.weekday, from: now)            // Sunday 1 ... Saturday 7
        return add(key(now), wd == 1 ? -6 : 2 - wd)
    }
    /// Tonight's dinner can be rated from 6 PM Eastern.
    static var isRatingTime: Bool { calendar.component(.hour, from: Date()) >= 18 }
    static func iso(_ d: Date = Date()) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: d)
    }
    static func fromISO(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}

// MARK: - Recipes

struct RecipePhoto: Codable, Hashable {
    var src: String
    var credit: String?
    var link: String?
    var scan: Bool?
    var url: URL? {
        if src.hasPrefix("https://") { return URL(string: src) }
        if src.hasPrefix("scans/") { return URL(string: src, relativeTo: Config.site)?.absoluteURL }
        return nil
    }
}

/// A recipe in the collection: an entry from recipes.json, or one added in an app.
struct RecipeEntry: Identifiable, Hashable {
    var file: String              // "chicken-tikka-masala.html", or "added-<doc id>"
    var status: String            // active, candidate, unproven
    var category: String
    var temp: String
    var tags: [String]
    var partial = false
    var handwritten = false
    var photo: RecipePhoto?
    // Added in an app
    var added = false
    var docID: String?
    var url: String?
    var addedBy: String?
    var household: String?
    var addedAt: String?
    /// Position in recipes.json; later entries were added more recently.
    var order = 0

    /// The id ratings, votes and the menu use: the file name without ".html".
    var id: String { file.hasSuffix(".html") ? String(file.dropLast(5)) : file }
}

struct RecipeStep: Codable, Hashable {
    var name: String?
    var text: String
}

/// What a recipe page says about itself (its JSON-LD).
struct RecipeInfo: Codable, Hashable {
    var name: String
    var description: String
    var ingredients: [String]
    var steps: [RecipeStep]
    var minutes: Int?
    var yield: String?
    /// The recipe's own notes (its Notes section, or an added recipe's notes), as Markdown so links work.
    var notes: String?
    /// Every scanned page of a hand-written recipe, in order ("scans/evernote/lemon-bread-1.jpg").
    var scans: [String]?

    /// "4 servings", "6 to 8 servings", "2 loaves"; a bare number reads as servings.
    var servings: String? {
        guard let y = yield?.trimmingCharacters(in: .whitespaces), !y.isEmpty else { return nil }
        return y.allSatisfy(\.isNumber) ? y + " servings" : y.replacingOccurrences(of: "-", with: " to ")
    }

    /// Descriptions that only say where a recipe was imported from aren't shown.
    var shownDescription: String {
        description.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("imported from") ? "" : description
    }

    static func parse(_ html: String) -> RecipeInfo? {
        guard let m = html.firstMatch(of: #/<script type="application\/ld\+json">([\s\S]*?)<\/script>/#),
              let json = try? JSONSerialization.jsonObject(with: Data(String(m.1).utf8)) as? [String: Any] else { return nil }
        var steps: [RecipeStep] = []
        func walk(_ item: Any?) {
            if let s = item as? String { steps.append(RecipeStep(name: nil, text: s)); return }
            if let a = item as? [Any] { a.forEach(walk); return }
            guard let d = item as? [String: Any] else { return }
            if d["@type"] as? String == "HowToSection" { walk(d["itemListElement"]); return }
            if let t = d["text"] as? String { steps.append(RecipeStep(name: d["name"] as? String, text: t)) }
        }
        walk(json["recipeInstructions"])
        return RecipeInfo(name: json["name"] as? String ?? "Recipe",
                          description: json["description"] as? String ?? "",
                          ingredients: json["recipeIngredient"] as? [String] ?? [],
                          steps: steps,
                          minutes: minutes(json["totalTime"] as? String),
                          yield: yieldText(json["recipeYield"]),
                          notes: notesSection(html),
                          scans: scanImages(html))
    }
    /// The page's Notes section (`<h2>Notes</h2>` then `<p class="note">` paragraphs), as Markdown.
    static func notesSection(_ html: String) -> String? {
        guard let start = html.range(of: "<h2>Notes</h2>") else { return nil }
        let rest = html[start.upperBound...]
        let section = rest.range(of: "</section>").map { rest[..<$0.lowerBound] } ?? rest
        let paras = section.matches(of: #/<p class="note">([\s\S]*?)<\/p>/#).map { markdown(String($0.1)) }.filter { !$0.isEmpty }
        return paras.isEmpty ? nil : paras.joined(separator: "\n\n")
    }
    /// The page's scanned pages (images under scans/ in its "scans" sections), in order, without repeats.
    static func scanImages(_ html: String) -> [String]? {
        var out: [String] = []
        for sec in html.matches(of: #/<section class="scans">([\s\S]*?)<\/section>/#) {
            for m in String(sec.1).matches(of: #/<img[^>]*\ssrc="(scans\/[^"]+)"/#) where !out.contains(String(m.1)) { out.append(String(m.1)) }
        }
        return out.isEmpty ? nil : out
    }
    /// Recipe-page HTML to Markdown: links kept, other tags dropped, entities decoded.
    static func markdown(_ html: String) -> String {
        var out = "", i = html.startIndex
        while i < html.endIndex {
            let rest = html[i...]
            if let m = rest.prefixMatch(of: #/<a\s[^>]*href="([^"]*)"[^>]*>([\s\S]*?)<\/a>/#) {
                let label = escape(decode(String(m.2).replacing(#/<[^>]+>/#, with: "")))
                let href = decode(String(m.1))
                out += href.hasPrefix("http") ? "[\(label)](\(href.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: ")", with: "%29")))" : label
                i = m.range.upperBound
            } else if let m = rest.prefixMatch(of: #/<[^>]*>/#) {
                i = m.range.upperBound
            } else {
                let next = rest.firstIndex(of: "<") ?? html.endIndex
                out += escape(decode(String(html[i..<(next == i ? html.index(after: i) : next)])))
                i = next == i ? html.index(after: i) : next
            }
        }
        return out.replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces)
    }
    private static func escape(_ s: String) -> String {
        var o = ""
        for c in s { if "\\`*_[]#".contains(c) { o.append("\\") }; o.append(c) }
        return o
    }
    private static let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "#39": "'", "nbsp": " ", "mdash": "—",
                                   "ndash": "–", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "hellip": "…", "deg": "°",
                                   "frac12": "½", "frac14": "¼", "frac34": "¾", "eacute": "é", "egrave": "è", "times": "×"]
    static func decode(_ s: String) -> String {
        s.replacing(#/&(#x?[0-9a-fA-F]+|[a-zA-Z]+[0-9]*);/#) { m in
            let name = String(m.1)
            if let e = entities[name] { return e }
            if name.hasPrefix("#x"), let n = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(n) { return String(Character(u)) }
            if name.hasPrefix("#"), let n = UInt32(name.dropFirst()), let u = Unicode.Scalar(n) { return String(Character(u)) }
            return String(m.0)
        }
    }
    static func yieldText(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let a = v as? [Any] { return a.lazy.compactMap { yieldText($0) }.first }
        return nil
    }
    /// "PT1H30M" -> 90
    static func minutes(_ iso: String?) -> Int? {
        guard let iso, let m = iso.firstMatch(of: #/PT(?:(\d+)H)?(?:(\d+)M)?/#) else { return nil }
        let t = (Int(m.1 ?? "0") ?? 0) * 60 + (Int(m.2 ?? "0") ?? 0)
        return t > 0 ? t : nil
    }
}

/// Loads recipes.json and every recipe page once, keeping a copy on the phone
/// so the app opens instantly; refreshed in the background once a day.
actor Catalog {
    private let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("recipes-cache-3.json")
    private struct Cache: Codable { var savedAt: Date; var info: [String: RecipeInfo] }

    func cached() -> [String: RecipeInfo] {
        guard let d = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: d) else { return [:] }
        return c.info
    }
    var cacheIsFresh: Bool {
        guard let d = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: d) else { return false }
        return Date().timeIntervalSince(c.savedAt) < 86400
    }

    func index() async throws -> [RecipeEntry] {
        var req = URLRequest(url: URL(string: "recipes.json", relativeTo: Config.site)!)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession.shared.data(for: req)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return (root["recipes"] as? [[String: Any]] ?? []).enumerated().compactMap { n, r in
            guard let file = r["file"] as? String, let status = r["status"] as? String, status != "retired" else { return nil }
            var photo: RecipePhoto?
            if let p = r["photo"] as? [String: Any], let src = p["src"] as? String {
                photo = RecipePhoto(src: src, credit: p["credit"] as? String, link: p["link"] as? String, scan: p["scan"] as? Bool)
            }
            return RecipeEntry(file: file, status: status, category: r["category"] as? String ?? "", temp: r["temp"] as? String ?? "",
                               tags: r["tags"] as? [String] ?? [], partial: r["partial"] as? Bool ?? false,
                               handwritten: r["handwritten"] as? Bool ?? false, photo: photo, order: n)
        }
    }

    /// Every recipe page's details, 12 at a time.
    func details(for files: [String], known: [String: RecipeInfo]) async -> [String: RecipeInfo] {
        var out = known
        await withTaskGroup(of: (String, RecipeInfo?).self) { group in
            var index = 0
            while index < min(12, files.count) {
                let f = files[index]; index += 1
                group.addTask { await Catalog.fetch(f) }
            }
            for await (file, info) in group {
                if let info { out[file] = info }
                if index < files.count {
                    let f = files[index]; index += 1
                    group.addTask { await Catalog.fetch(f) }
                }
            }
        }
        if let d = try? JSONEncoder().encode(Cache(savedAt: Date(), info: out)) { try? d.write(to: cacheURL) }
        return out
    }

    static func fetch(_ file: String) async -> (String, RecipeInfo?) {
        guard let url = URL(string: file, relativeTo: Config.site) else { return (file, nil) }
        var req = URLRequest(url: url); req.cachePolicy = .reloadRevalidatingCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return (file, nil) }
        return (file, RecipeInfo.parse(String(decoding: data, as: UTF8.self)))
    }
}

// MARK: - Ratings

struct Rating: Hashable {
    var stars: Int?
    var comment: String
    var updatedAt: String
    var household: String
}

/// A note someone in the family added to a recipe (Cooking > Steps > Add a Note), kept apart from the
/// recipe's own notes. One document per note in recipeNotes, shared by every household's app.
struct FamilyNote: Identifiable, Hashable {
    var id: String
    var recipeID: String
    var text: String
    var author: String
    var household: String
    var createdAt: String
    var updatedAt: String
    /// "James · Dec 17"
    var byline: String {
        guard let d = Day.fromISO(createdAt) else { return author }
        let f = DateFormatter(); f.timeZone = Day.tz; f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d"
        return author + " · " + f.string(from: d)
    }
}

enum RatingScale {
    static let text = [1: "Didn't work: not worth repeating", 2: "Edible, but something was off", 3: "Solid: fine to make again",
                       4: "Good: want it in regular rotation", 5: "Favorite: always excited to see it planned"]
}

enum RecipeCategory {
    static let all: [(value: String, label: String)] = [("chicken", "Chicken"), ("beef", "Beef"), ("pork", "Pork"), ("seafood", "Seafood"), ("vegetarian", "Vegetarian")]
    static func label(_ v: String) -> String { all.first { $0.value == v }?.label ?? v.capitalized }
    static let symbols = ["chicken": "bird", "beef": "fork.knife", "pork": "fork.knife", "seafood": "fish", "vegetarian": "leaf"]
    static let temps: [(value: String, label: String)] = [("hot", "Hot"), ("cold", "Cold")]
    static let statuses: [(value: String, label: String)] = [("active", "Cooked & rated"), ("candidate", "New finds"), ("handwritten", "Hand-written")]
    static let tags: [(value: String, label: String)] = [("quick", "Quick"), ("slow-cooker", "Slow cooker"), ("one-pan", "One pan"), ("grill", "Grill"),
        ("pasta", "Pasta"), ("soup", "Soup"), ("salad", "Salad"), ("casserole", "Casserole"), ("stir-fry", "Stir-fry"), ("tacos", "Tacos"), ("pizza", "Pizza")]
}

// MARK: - The planner

@Observable @MainActor
final class PlannerModel {
    let auth: FamilyAuth
    var db: Firestore { Firestore(auth: auth) }
    private let catalog = Catalog()
    let household = HouseholdInfo.family

    // Recipes
    var baseEntries: [RecipeEntry] = []
    var shared: [String: [String: Any]] = [:]     // sharedRecipes doc id -> fields
    var info: [String: RecipeInfo] = [:]          // file -> details
    var entries: [RecipeEntry] = []
    var catalogLoaded = false

    // Shared with the family
    var menu: [String: String] = [:]              // date key -> recipe id
    var votes: [String: [String]] = [:]           // this week: recipe id -> names
    var otherVotes: [String: [String: [String]]] = [:]   // household id -> recipe id -> names
    var queue: [String: (addedBy: String, addedAt: String)] = [:]
    var removed: Set<String> = []                 // recipe ids dismissed from New finds
    var ratings: [String: [String: Rating]] = [:] // recipe id -> person -> rating
    var familyNotes: [String: [FamilyNote]] = [:]  // recipe id -> notes, oldest first
    var people: [String: People] = [:]            // household id -> people
    var errorMessage: String?

    // This phone
    var currentUser: String? = UserDefaults.standard.string(forKey: "familyDinners.user") {
        didSet { UserDefaults.standard.set(currentUser, forKey: "familyDinners.user") }
    }
    var weekStart: String = {
        let saved = UserDefaults.standard.string(forKey: "familyDinners.weekStart") ?? ""
        return saved >= Day.add(Day.today, -7) && saved.count == 10 ? saved : Day.today
    }() {
        didSet {
            if weekStart < earliestStart { weekStart = earliestStart }
            UserDefaults.standard.set(weekStart == Day.today ? nil : weekStart, forKey: "familyDinners.weekStart")
        }
    }
    var earliestStart: String { Day.add(Day.today, -7) }
    let week = Day.weekKey()
    private var refreshCount = 0

    init(auth: FamilyAuth) { self.auth = auth }

    // MARK: People

    var myPeople: People {
        var p = people["family"] ?? People(members: household.defaultMembers, menuSetters: household.defaultSetters)
        if !p.members.contains(household.owner) { p.members.insert(household.owner, at: 0) }
        p.menuSetters = p.menuSetters.filter(p.members.contains)
        if !p.menuSetters.contains(household.owner) { p.menuSetters.insert(household.owner, at: 0) }
        return p
    }
    var members: [String] { myPeople.members }
    var canSetMenu: Bool { currentUser.map(myPeople.menuSetters.contains) ?? false }
    var isOwner: Bool { currentUser == household.owner }

    func householdTitle(of person: String) -> String {
        if members.contains(person) { return household.title }
        for h in HouseholdInfo.others where (people[h.id]?.members ?? h.defaultMembers).contains(person) { return h.title }
        return ""
    }

    // MARK: Lookups

    var byID: [String: RecipeEntry] = [:]
    func entry(_ id: String) -> RecipeEntry? { byID[id] }
    func recipe(_ id: String) -> RecipeInfo? { entry(id).flatMap { info[$0.file] } }
    func name(_ id: String) -> String { recipe(id)?.name ?? id }

    /// This household's ratings of a recipe.
    func myRatings(_ id: String) -> [(String, Rating)] {
        (ratings[id] ?? [:]).filter { members.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    func otherRatings(_ id: String) -> [(String, Rating)] {
        (ratings[id] ?? [:]).filter { !members.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    func average(_ id: String) -> Double? {
        let s = myRatings(id).compactMap { $0.1.stars }
        return s.isEmpty ? nil : Double(s.reduce(0, +)) / Double(s.count)
    }
    func mine(_ id: String) -> Rating? { currentUser.flatMap { ratings[id]?[$0] } }

    /// "45 min · ★ 4.5", "Not yet tried" for recipes nobody has cooked through the app.
    func meta(_ e: RecipeEntry, category: Bool = false) -> String {
        var parts: [String] = []
        if category, !e.category.isEmpty { parts.append(RecipeCategory.label(e.category)) }
        if let m = info[e.file]?.minutes { parts.append(m >= 60 && m % 60 == 0 ? "\(m / 60) hr" : "\(m) min") }
        if let a = average(e.id) { parts.append(Self.starsText(a)) }
        else if e.handwritten { parts.append("Hand-written card") }
        else { parts.append(e.status == "unproven" ? "Not yet tried" : "Not yet rated") }
        return parts.joined(separator: " · ")
    }
    /// The Recipes list's second line: "Pasta · Hot · 4.5 stars", "Chicken · Hot · Up Next".
    func listMeta(_ e: RecipeEntry) -> String {
        var parts: [String] = []
        if !e.category.isEmpty { parts.append(RecipeCategory.label(e.category)) }
        if let t = RecipeCategory.temps.first(where: { $0.value == e.temp }) { parts.append(t.label) }
        if queue[e.id] != nil { parts.append("Up Next") }
        else if let a = average(e.id) { parts.append(Self.starsText(a)) }
        else if e.handwritten { parts.append("Hand-written") }
        else if e.status == "candidate" { parts.append("New find") }
        return parts.joined(separator: " · ")
    }
    /// "★★★★½" for 4.5: five places, filled, a half, then empty, to the nearest half star.
    /// Shown with MetaText, which colors them and has VoiceOver say "4.5 stars".
    static func starsText(_ a: Double) -> String {
        let r = (a * 2).rounded() / 2, full = Int(r), half = r > Double(full)
        return String(repeating: "★", count: full) + (half ? "½" : "") + String(repeating: "☆", count: 5 - full - (half ? 1 : 0))
    }
    /// The words VoiceOver says for a line with starsText in it: "★★★★½" -> "4.5 stars".
    static func spoken(_ s: String) -> String {
        s.replacing(#/[★☆½]{5}/#) { m in
            let t = m.output, n = Double(t.filter { $0 == "★" }.count) + (t.contains("½") ? 0.5 : 0)
            return (n == n.rounded() ? String(Int(n)) : String(n)) + (n == 1 ? " star" : " stars")
        }
    }

    /// "GMP: 1 vote · BMP: 2 votes"
    func otherVotesText(_ id: String) -> String {
        HouseholdInfo.others.compactMap { h in
            let n = otherVotes[h.id]?[id]?.count ?? 0
            return n > 0 ? "\(h.title): \(n) vote\(n == 1 ? "" : "s")" : nil
        }.joined(separator: " · ")
    }
    func otherAverageText(_ id: String) -> String {
        var groups: [String: [Int]] = [:]
        for (name, r) in otherRatings(id) { if let s = r.stars { groups[householdTitle(of: name).isEmpty ? "Others" : householdTitle(of: name), default: []].append(s) } }
        return groups.sorted { $0.key < $1.key }.map { "\($0.key): ★ " + String(format: "%.1f", Double($0.value.reduce(0, +)) / Double($0.value.count)) }.joined(separator: " · ")
    }

    var weekDays: [String] { (0..<7).map { Day.add(weekStart, $0) } }

    /// The last 2 dinners (in the last 3 days) to rate, or, once rated, to show with your stars and Change (Figma 1d).
    var rateableNights: [String] {
        guard currentUser != nil else { return [] }
        let oldest = Day.add(Day.today, -3)
        return menu.keys.filter { $0 < Day.today && $0 >= oldest }.sorted(by: >).prefix(2).map { $0 }
    }
    /// Your stars for the dinner on that night, if you rated it that day or later
    /// (a rating from before then was for an earlier time you had it).
    func myStars(night key: String) -> Int? {
        guard let me = currentUser, let id = menu[key], let r = ratings[id]?[me], let s = r.stars, let at = Day.fromISO(r.updatedAt),
              Day.key(at) >= key else { return nil }
        return s
    }
    var earlierNights: [String] {
        let rate = Set(rateableNights)
        let oldest = Day.add(Day.today, -14)
        return menu.keys.filter { $0 < Day.today && $0 >= oldest && !rate.contains($0) }.sorted(by: >)
    }

    var upNext: [RecipeEntry] {
        queue.sorted { $0.value.addedAt < $1.value.addedAt }.compactMap { entry($0.key) }
    }

    // MARK: Loading

    func start() async {
        let cached = await catalog.cached()
        if !cached.isEmpty { info = cached }
        await refresh(full: true)
        await loadCatalog()
    }

    func loadCatalog() async {
        do {
            baseEntries = try await catalog.index()
            rebuildEntries()
            if !catalogLoaded {
                catalogLoaded = !info.isEmpty
            }
            let fresh = await catalog.cacheIsFresh
            let missing = baseEntries.map(\.file).filter { info[$0] == nil }
            let files = fresh ? missing : baseEntries.map(\.file)
            if !files.isEmpty {
                let got = await catalog.details(for: files, known: info)
                info.merge(got) { _, new in new }
                rebuildEntries()
            }
            catalogLoaded = true
        } catch {
            errorMessage = "Couldn't load the recipes. Pull down to try again."
        }
    }

    private func rebuildEntries() {
        var added: [RecipeEntry] = []
        for (id, r) in shared {
            guard let name = r["name"] as? String, !name.isEmpty else { continue }
            let file = "added-" + id
            let minutes = r["minutes"] as? Int
            let notes = (r["notes"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            info[file] = RecipeInfo(name: name, description: "", ingredients: r["ingredients"] as? [String] ?? [],
                                    steps: (r["steps"] as? [String] ?? []).map { RecipeStep(name: nil, text: $0) }, minutes: minutes,
                                    notes: notes.isEmpty ? nil : notes)
            let url = (r["url"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil }
            added.append(RecipeEntry(file: file, status: "active", category: r["category"] as? String ?? "", temp: "hot", tags: [],
                                     added: true, docID: id, url: url, addedBy: r["addedBy"] as? String, household: r["household"] as? String,
                                     addedAt: r["addedAt"] as? String, order: 1_000_000))
        }
        entries = baseEntries + added.sorted { (info[$0.file]?.name ?? "") < (info[$1.file]?.name ?? "") }
        byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Small documents every time; ratings, added recipes and dismissals every third time.
    func refresh(full: Bool = false) async {
        refreshCount += 1
        let everything = full || refreshCount % 3 == 0
        do {
            let db = self.db
            let menuKeys = (-14...20).map { Day.add(Day.today, $0) }
            let ws = Day.add(weekStart, 0)
            let keys = Set(menuKeys + (0..<7).map { Day.add(ws, $0) })
            var docs = keys.map { "menu/" + $0 }
            docs += ["votes/" + week, "queue/shared", "settings/people"]
            docs += HouseholdInfo.others.flatMap { [$0.path + "votes/" + week, $0.path + "settings/people"] }
            let got = try await db.batchGet(docs)

            var m: [String: String] = [:]
            for k in keys { if let id = got["menu/" + k]?["recipeId"] as? String, !id.isEmpty { m[k] = id } }
            menu = m
            votes = (got["votes/" + week] ?? [:]).compactMapValues { $0 as? [String] }
            queue = (got["queue/shared"] ?? [:]).compactMapValues { v -> (addedBy: String, addedAt: String)? in
                guard let d = v as? [String: Any] else { return nil }
                return (d["addedBy"] as? String ?? "", d["addedAt"] as? String ?? "")
            }
            var p: [String: People] = [:]
            if let d = got["settings/people"], let mem = d["members"] as? [String] { p["family"] = People(members: mem, menuSetters: d["menuSetters"] as? [String] ?? []) }
            for h in HouseholdInfo.others {
                otherVotes[h.id] = (got[h.path + "votes/" + week] ?? [:]).compactMapValues { $0 as? [String] }
                if let d = got[h.path + "settings/people"], let mem = d["members"] as? [String] { p[h.id] = People(members: mem, menuSetters: d["menuSetters"] as? [String] ?? []) }
            }
            people = p
            if let me = currentUser, !members.contains(me) { currentUser = nil }

            if everything {
                async let r = db.list("personRatings")
                async let s = db.list("sharedRecipes")
                async let o = db.list("recipeOverrides")
                var rs: [String: [String: Rating]] = [:]
                for d in try await r {
                    let ppl = d.fields["people"] as? [String: Any] ?? [:]
                    rs[d.id] = ppl.compactMapValues { v in
                        guard let v = v as? [String: Any] else { return nil }
                        return Rating(stars: v["stars"] as? Int, comment: v["comment"] as? String ?? "",
                                      updatedAt: v["updatedAt"] as? String ?? "", household: v["household"] as? String ?? "")
                    }
                }
                ratings = rs
                // Separate, so the rest still loads if this collection's rules aren't published yet.
                if let docs = try? await db.list("recipeNotes") {
                    var notes: [String: [FamilyNote]] = [:]
                    for d in docs {
                        let f = d.fields
                        guard let rid = f["recipeId"] as? String, let text = f["text"] as? String, !text.isEmpty else { continue }
                        notes[rid, default: []].append(FamilyNote(id: d.id, recipeID: rid, text: text, author: f["author"] as? String ?? "",
                                                                  household: f["household"] as? String ?? "", createdAt: f["createdAt"] as? String ?? "",
                                                                  updatedAt: f["updatedAt"] as? String ?? ""))
                    }
                    familyNotes = notes.mapValues { $0.sorted { $0.createdAt < $1.createdAt } }
                }
                let sharedDocs = try await s
                let overrideDocs = try await o
                shared = Dictionary(uniqueKeysWithValues: sharedDocs.map { ($0.id, $0.fields) })
                removed = Set(overrideDocs.filter { $0.fields["removed"] as? Bool == true }.map(\.id))
                rebuildEntries()
            }
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't reach the family database. Check your internet connection."
        }
    }

    // MARK: Changes

    private func save(_ writes: [FSWrite]) async {
        do { try await db.commit(writes); errorMessage = nil }
        catch { errorMessage = "Couldn't save that: \(error.localizedDescription)" }
        await refresh(full: true)
    }

    func toggleVote(_ id: String) async {
        guard let me = currentUser else { return }
        let has = votes[id]?.contains(me) ?? false
        votes[id] = has ? votes[id]!.filter { $0 != me } : (votes[id] ?? []) + [me]
        await save([FSWrite.array("votes/" + week, id, add: has ? [] : [me], remove: has ? [me] : [])])
    }

    /// Puts a recipe on a day (or clears the day with nil). Menu setters only.
    func setMenu(_ dateKey: String, _ id: String?) async {
        guard canSetMenu, let me = currentUser else { return }
        menu[dateKey] = id
        await save([menuWrite(dateKey, id, me)])
    }
    func move(from: String, to: String) async {
        guard canSetMenu, let me = currentUser, let id = menu[from] else { return }
        menu[to] = id; menu[from] = nil
        await save([menuWrite(to, id, me), menuWrite(from, nil, me)])
    }
    private func menuWrite(_ key: String, _ id: String?, _ me: String) -> FSWrite {
        FSWrite.update("menu/" + key, [(["recipeId"], id.map { $0 as Any } ?? NSNull()), (["setBy"], me), (["setAt"], Day.iso())])
    }

    func toggleUpNext(_ id: String) async {
        guard let me = currentUser else { return }
        if queue[id] != nil {
            queue[id] = nil
            await save([FSWrite.update("queue/shared", [([id], nil)])])
        } else {
            let now = Day.iso()
            queue[id] = (me, now)
            await save([FSWrite.update("queue/shared", [([id], ["addedBy": me, "addedAt": now] as [String: Any])])])
        }
    }

    /// Saves this person's stars and note. Pass nil stars to keep the current ones, 0 to clear them.
    func rate(_ id: String, stars: Int?, comment: String?) async {
        guard let me = currentUser else { return }
        let old = ratings[id]?[me]
        let r = Rating(stars: stars == nil ? old?.stars : (stars == 0 ? nil : stars), comment: comment ?? old?.comment ?? "", updatedAt: Day.iso(), household: household.id)
        ratings[id, default: [:]][me] = r
        let value: [String: Any] = ["stars": r.stars.map { $0 as Any } ?? NSNull(), "comment": r.comment, "updatedAt": r.updatedAt, "household": r.household]
        await save([FSWrite.update("personRatings/" + id, [(["people", me], value)])])
    }

    // MARK: Family notes

    func addNote(_ recipeID: String, text: String) async -> Bool {
        guard let me = currentUser else { return false }
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        guard !t.isEmpty else { return false }
        let now = Day.iso()
        let note = FamilyNote(id: Self.newID(), recipeID: recipeID, text: t, author: me, household: household.id, createdAt: now, updatedAt: now)
        familyNotes[recipeID, default: []].append(note)
        return await saveNote([FSWrite.create("recipeNotes/" + note.id, ["recipeId": recipeID, "text": t, "author": me,
                                                                       "household": household.id, "createdAt": now, "updatedAt": now])])
    }
    func updateNote(_ note: FamilyNote, text: String) async -> Bool {
        guard note.author == currentUser else { return false }
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        guard !t.isEmpty else { return false }
        let now = Day.iso()
        if let i = familyNotes[note.recipeID]?.firstIndex(where: { $0.id == note.id }) {
            familyNotes[note.recipeID]?[i].text = t; familyNotes[note.recipeID]?[i].updatedAt = now
        }
        return await saveNote([FSWrite.update("recipeNotes/" + note.id, [(["text"], t), (["updatedAt"], now)])])
    }
    func deleteNote(_ note: FamilyNote) async -> Bool {
        guard note.author == currentUser else { return false }
        familyNotes[note.recipeID]?.removeAll { $0.id == note.id }
        return await saveNote([FSWrite.delete("recipeNotes/" + note.id)])
    }
    private func saveNote(_ writes: [FSWrite]) async -> Bool {
        do { try await db.commit(writes); errorMessage = nil; await refresh(full: true); return true }
        catch { errorMessage = "Couldn't save the note: \(error.localizedDescription)"; await refresh(full: true); return false }
    }
    static func newID() -> String {
        String((0..<20).map { _ in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
    }

    /// Adds a recipe for every app, or with `replacing`, changes one this household added
    /// (keeping who added it and when, so its ratings, votes and menu days stay attached).
    func addRecipe(name: String, category: String, minutes: Int?, url: String, ingredients: String, steps: String, notes: String,
                   replacing: String? = nil) async -> Bool {
        guard let me = currentUser else { return false }
        func lines(_ t: String) -> [String] { t.split(whereSeparator: \.isNewline).map { String($0.trimmingCharacters(in: .whitespaces).prefix(500)) }.filter { !$0.isEmpty }.prefix(60).map { $0 } }
        var data: [String: Any] = ["name": name, "category": category, "notes": String(notes.prefix(1000)), "ingredients": lines(ingredients),
                                   "steps": lines(steps), "addedBy": me, "household": household.id, "addedAt": Day.iso()]
        if let minutes, minutes > 0, minutes <= 1440 { data["minutes"] = minutes }
        if !url.isEmpty { data["url"] = url }
        if let replacing, let old = shared[replacing] {
            data["addedBy"] = old["addedBy"] ?? me
            data["addedAt"] = old["addedAt"] ?? data["addedAt"]
        }
        let docID = replacing ?? String((0..<20).map { _ in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        do {
            try await db.commit([FSWrite.create("sharedRecipes/" + docID, data, replace: replacing != nil)])
            await refresh(full: true)
            return true
        } catch {
            errorMessage = "Couldn't save the recipe: \(error.localizedDescription)"
            return false
        }
    }

    func deleteRecipe(_ e: RecipeEntry) async {
        guard let id = e.docID, e.household == household.id else { return }
        await save([FSWrite.delete("sharedRecipes/" + id)])
    }

    /// Saves the People list. Only menu setters; only the owner changes who sets the menu.
    func savePeople(members: [String], setters: [String]) async {
        guard canSetMenu, let me = currentUser else { return }
        var mem = members
        if !mem.contains(household.owner) { mem.insert(household.owner, at: 0) }
        var set = isOwner ? setters : myPeople.menuSetters
        var seen = Set<String>()
        set = ([household.owner] + set).filter { seen.insert($0).inserted }
        set = set.filter(mem.contains)
        people["family"] = People(members: mem, menuSetters: set)
        await save([FSWrite.create("settings/people", ["members": mem, "menuSetters": set, "updatedBy": me, "updatedAt": Day.iso()], replace: true)])
    }
}
