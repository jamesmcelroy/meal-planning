import Foundation

/// A dinner on the Meal Plan in the coming week.
struct Dinner: Identifiable, Hashable {
    let dateKey: String          // "2026-12-18", the menu document's id
    let recipe: ShoppingRecipe
    var id: String { dateKey }

    var dayLabel: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: dateKey) else { return dateKey }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
        let out = DateFormatter(); out.dateFormat = "EEE MMM d"
        return out.string(from: d)
    }
    static func == (a: Dinner, b: Dinner) -> Bool { a.dateKey == b.dateKey && a.recipe.file == b.recipe.file }
    func hash(into h: inout Hasher) { h.combine(dateKey); h.combine(recipe.file) }
}

/// Loads the week's dinners and their ingredients, the same way the website does:
/// built-in recipes from each recipe page's JSON-LD, added ones from sharedRecipes.
actor RecipeLoader {
    private var cache: [String: ShoppingRecipe] = [:]

    static func dateKeys(days: Int = 7) -> [String] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.calendar = Calendar(identifier: .gregorian)
        return (0..<days).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) }.map(f.string)
    }

    func weekDinners(_ db: Firestore) async throws -> [Dinner] {
        let keys = Self.dateKeys()
        let menu = try await db.batchGet(keys.map { "menu/" + $0 })
        var out: [Dinner] = []
        for key in keys {
            guard let file = menu["menu/" + key]?["recipeId"] as? String, !file.isEmpty else { continue }
            if let r = try await recipe(file, db) { out.append(Dinner(dateKey: key, recipe: r)) }
        }
        return out
    }

    func recipe(_ file: String, _ db: Firestore) async throws -> ShoppingRecipe? {
        if let r = cache[file] { return r }
        var result: ShoppingRecipe?
        if file.hasPrefix("added-") {
            if let d = try await db.get("sharedRecipes/" + String(file.dropFirst(6))) {
                result = ShoppingRecipe(file: file, name: d["name"] as? String ?? "Recipe",
                                        ingredients: d["ingredients"] as? [String] ?? [])
            }
        } else if let url = URL(string: file, relativeTo: Config.site) {
            var req = URLRequest(url: url); req.cachePolicy = .reloadRevalidatingCacheData
            let (data, _) = try await URLSession.shared.data(for: req)
            let html = String(decoding: data, as: UTF8.self)
            if let m = html.firstMatch(of: #/<script type="application\/ld\+json">([\s\S]*?)<\/script>/#),
               let json = try? JSONSerialization.jsonObject(with: Data(String(m.1).utf8)) as? [String: Any] {
                result = ShoppingRecipe(file: file, name: json["name"] as? String ?? file,
                                        ingredients: json["recipeIngredient"] as? [String] ?? [])
            }
        }
        if let result { cache[file] = result }
        return result
    }
}
