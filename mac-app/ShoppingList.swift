import Foundation

// Turns recipe ingredient lines ("1 1/2 lb chicken thighs, cut up") into one
// combined shopping list: matching ingredients are added together and pantry
// staples (salt, pepper, oil, water) are set apart.

struct ShoppingRecipe {
    let file: String
    let name: String
    let ingredients: [String]
}

struct ParsedIngredient {
    var amount: Double?        // nil when the line has no number ("Paprika")
    var unit: String           // "" for counted things ("2 onions")
    var size: String           // "14.5 oz" from "1 (14.5 oz) can tomatoes"
    var name: String           // "chicken thighs"
    var key: String            // "chicken thigh", used to match lines across recipes
    var isStaple: Bool
}

final class ShoppingItem {
    let key: String
    var names: [String] = []                       // each way a recipe wrote the name
    var amounts: [String: Double] = [:]            // unit (or "can|14.5 oz") -> total
    var unitOrder: [String] = []
    var unmeasured = false                         // some recipe gave no amount
    var recipes: [String] = []
    var isStaple = false
    var include = true
    var customTitle: String?                       // wording changed in the review list
    init(key: String) { self.key = key }

    /// "3 cups chicken broth", "2 onions", "2 cans (14.5 oz) diced tomatoes".
    var title: String { customTitle ?? autoTitle }
    var autoTitle: String {
        let parts = unitOrder.compactMap { u -> String? in
            guard let total = amounts[u] else { return nil }
            return ShoppingList.describe(total, unitKey: u)
        }
        let countOnly = unitOrder == [""]
        let total = amounts[""] ?? 0
        let name = ShoppingList.pickName(names, plural: countOnly && total > 1, key: key)
        if parts.isEmpty { return ShoppingList.capitalized(name) }
        if parts.count == 1 { return parts[0] + " " + name }
        return ShoppingList.capitalized(name) + " (" + parts.joined(separator: " + ") + ")"
    }
    var detail: String { recipes.joined(separator: ", ") }
}

enum ShoppingList {
    /// Tap water and ice never go on a grocery list.
    static func neverBuy(_ key: String) -> Bool {
        let words = key.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        guard words.contains("water") || words == ["ice"] || words == ["ice", "cube"] else { return false }
        if words.starts(with: ["reserved", "pasta"]) { return true }
        let tap: Set<String> = ["water", "hot", "cold", "warm", "lukewarm", "boiling", "ice", "iced", "tap", "room", "temperature", "very", "filtered", "or", "and", "cube", "cubes"]
        return words.allSatisfy { tap.contains($0) }
    }

    static func build(_ recipes: [ShoppingRecipe]) -> [ShoppingItem] {
        var items: [String: ShoppingItem] = [:], order: [String] = []
        for r in recipes {
            for line in r.ingredients {
                guard let p = parse(line) else { continue }
                if neverBuy(p.key) { continue }
                let item = items[p.key] ?? { let i = ShoppingItem(key: p.key); items[p.key] = i; order.append(p.key); return i }()
                if !item.names.contains(p.name) { item.names.append(p.name) }
                if !item.recipes.contains(r.name) { item.recipes.append(r.name) }
                item.isStaple = item.isStaple || p.isStaple
                if let a = p.amount {
                    var unitKey = p.unit
                    var value = a
                    if let (base, factor) = baseUnit[p.unit] { unitKey = base; value = a * factor }
                    if !p.size.isEmpty { unitKey += "|" + p.size }
                    if item.amounts[unitKey] == nil { item.unitOrder.append(unitKey) }
                    item.amounts[unitKey, default: 0] += value
                } else {
                    item.unmeasured = true
                }
            }
        }
        let list = order.map { items[$0]! }
        // Canned tomatoes ("1 can (14.5 oz) diced tomatoes")
        for i in list where !i.isStaple && i.key.contains("tomato") && !i.unitOrder.isEmpty
            && i.unitOrder.allSatisfy({ $0.hasPrefix("can") || $0.hasPrefix("jar") }) { i.isStaple = true }
        // A tablespoon or less of something that keeps in a jar or bottle is almost always on hand.
        for i in list where !i.isStaple && !i.unitOrder.isEmpty && i.unitOrder.allSatisfy({ $0 == "tsp" })
            && (i.amounts["tsp"] ?? 99) <= 3 && !isFresh(i.key) { i.isStaple = true }
        list.forEach { $0.include = !$0.isStaple }
        return list
    }

    // MARK: Parsing one line

    static func parse(_ raw: String) -> ParsedIngredient? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.hasSuffix(":") { return nil }                 // section headings ("Steak:")
        if s.lowercased().hasPrefix("for the ") { return nil }
        for (f, v) in fractions { s = s.replacingOccurrences(of: f, with: " " + v) }
        s = s.replacingOccurrences(of: "\u{2013}", with: "-").replacingOccurrences(of: "\u{2014}", with: "-")
        s = s.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)

        // Amount: "2", "1 1/2", "1/4", "1.5", "2-3" (the larger number), "2 to 3"
        var amount: Double?
        if let m = s.firstMatch(of: #/^(\d+(?:\.\d+)?)(?:[\s-]+(\d+)\/(\d+))?(?:\/(\d+))?(?:\s*(?:-|to)\s*(\d+(?:\.\d+)?(?:\s+\d+\/\d+)?(?:\/\d+)?))?\s*/#) {
            let whole = Double(m.1) ?? 0
            if let d = m.4, let dd = Double(d), dd > 0 { amount = whole / dd }            // "1/4"
            else if let n = m.2, let d = m.3, let nn = Double(n), let dd = Double(d), dd > 0 { amount = whole + nn / dd }
            else { amount = whole }
            if let hi = m.5 { amount = number(String(hi)) ?? amount }
            s = String(s[m.range.upperBound...])
        }

        // Package size in parentheses right after the amount: "1 (14.5 oz) can …"
        var size = ""
        if amount != nil, let m = s.firstMatch(of: #/^\(\s*([\d.\/ ]+\s*-?\s*[a-zA-Z.]+)\s*\)\s*/#) {
            size = normalizeSize(String(m.1))
            s = String(s[m.range.upperBound...])
        }

        // "1/2 of a 12 oz box", "4 6 oz chicken breasts", "12 6-inch tortillas"
        if amount != nil {
            s = s.replacing(#/^(?i)of (a |an )?/#, with: "")
            if size.isEmpty, let m = s.firstMatch(of: #/^(\d+(?:\.\d+)?)\s*-?\s*(oz|ounce|ounces|lb|lbs|inch|")\.?\s+/#) {
                let u = String(m.2) == "\"" ? "inch" : (units[String(m.2).lowercased()] ?? String(m.2))
                size = sizeText(Double(m.1) ?? 0, u)
                s = String(s[m.range.upperBound...])
            }
        }

        // Unit
        var unit = ""
        if amount != nil {
            let words = s.split(separator: " ", maxSplits: 1).map(String.init)
            if let w = words.first {
                let k = w.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
                if let u = units[k] ?? (w == "T" ? "tbsp" : nil) ?? (w == "t" ? "tsp" : nil) {
                    unit = u
                    s = words.count > 1 ? words[1] : ""
                }
            }
            // "14.5 oz can petite diced tomatoes": a size followed by a container
            if ["oz", "lb", "g", "ml"].contains(unit) {
                let words2 = s.split(separator: " ", maxSplits: 1).map(String.init)
                if let w = words2.first, let c = units[w.lowercased()], containers.contains(c) {
                    size = sizeText(amount!, unit); unit = c; amount = 1
                    s = words2.count > 1 ? words2[1] : ""
                }
            }
            // "1 can (14.5 oz) diced tomatoes"
            if size.isEmpty, containers.contains(unit), let m = s.firstMatch(of: #/^\(\s*([\d.\/ ]+\s*-?\s*[a-zA-Z.]+)\s*\)\s*/#) {
                size = normalizeSize(String(m.1))
                s = String(s[m.range.upperBound...])
            }
            if s.lowercased().hasPrefix("of ") { s = String(s.dropFirst(3)) }
        }

        let name = cleanName(s)
        if name.isEmpty { return nil }
        return ParsedIngredient(amount: amount, unit: unit, size: size, name: name,
                                key: matchKey(name), isStaple: isStaple(name))
    }

    static func cleanName(_ text: String) -> String {
        var s = text
        // Drop notes in parentheses, and everything after the first comma or " - "
        s = s.replacing(#/\([^)]*\)?/#, with: " ").replacingOccurrences(of: ")", with: " ")
        s = s.replacing(#/(?i)\b(boneless|skinless|bone-in|skin-on),\s*/#) { m in String(m.1) + " " }
        s = s.replacing(#/(?i)^(a\s+)?(pinch|dash|splash|drizzle|handful)( of)?\s+/#, with: "")
        if let r = s.range(of: " - ") { s = String(s[..<r.lowerBound]) }
        if let r = s.range(of: ";") { s = String(s[..<r.lowerBound]) }
        if let r = s.range(of: " for ", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        // The name is the first part between commas that isn't only prep words
        // ("cooked, cooled rice" -> "rice"; "onion, chopped" -> "onion").
        for part in s.split(separator: ",") {
            let name = cleanWords(String(part))
            if !name.isEmpty { return name }
        }
        return ""
    }

    static func cleanWords(_ text: String) -> String {
        var lower = " " + text.lowercased().replacingOccurrences(of: "vinnegar", with: "vinegar") + " "
        for phrase in dropPhrases { lower = lower.replacingOccurrences(of: " " + phrase + " ", with: " ") }
        var words = lower.split(separator: " ").map(String.init)
        // Prep words at the start ("finely chopped fresh parsley" -> "parsley")
        while let w = words.first, prepWords.contains(w) || ["and", "of"].contains(w) { words.removeFirst() }
        while let w = words.last, prepWords.contains(w) || ["and", "or", "to", "plus", "with", "of"].contains(w) { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .*"))
    }

    /// Matching key: singular, without words that don't change what you buy.
    static func matchKey(_ name: String) -> String {
        var words = name.split(separator: " ").map(String.init).filter { !["fresh", "large", "medium", "small", "boneless", "skinless", "lean", "extra-lean"].contains($0) }
        if words.isEmpty { words = name.split(separator: " ").map(String.init) }
        if let last = words.last { words[words.count - 1] = singular(last) }
        let k = words.joined(separator: " ")
        return aliases[k] ?? k
    }

    static func singular(_ w: String) -> String {
        if keepS.contains(w) || w.count < 4 { return w }
        if w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("oes") || w.hasSuffix("ches") || w.hasSuffix("shes") { return String(w.dropLast(2)) }
        if w.hasSuffix("ves") && ["leaves", "loaves", "halves"].contains(w) { return String(w.dropLast(3)) + (w == "leaves" ? "f" : w == "loaves" ? "f" : "f") }
        if w.hasSuffix("s") && !w.hasSuffix("ss") && !w.hasSuffix("us") { return String(w.dropLast()) }
        return w
    }

    /// Pantry staples: salt, pepper, cooking oil and water; spices, dried herbs
    /// and seasonings; vinegars and extracts; and baking basics.
    static func isStaple(_ name: String) -> Bool {
        let words = name.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        if isPantryBasic(words) { return true }
        if words.contains(where: { ["salt", "pepper", "oil", "water", "spray", "ice"].contains($0) }),
           words.allSatisfy({ stapleWords.contains($0) }) { return true }
        if words.contains(where: { ["garlic", "rice", "potato", "sprig", "sprigs", "juice"].contains($0) }) && !words.contains(where: { ["powder", "salt", "vinegar"].contains($0) }) { return false }
        if words.contains(where: { ["vinegar", "vinnegar", "extract", "seasoning", "worcestershire", "spice", "spices", "powder", "bouillon"].contains($0) }) { return true }
        if words.contains("flakes"), words.contains(where: { ["pepper", "chili", "chile", "parsley"].contains($0) }) { return true }
        if words.first == "dried" { return true }
        if words.first == "ground", words.count > 1, !groundMeats.contains(where: { words.dropFirst().contains($0) }) { return true }
        let key = matchKey(name)
        if pantryNames.contains(key) || pantryNames.contains(name) { return true }
        // "cumin seeds", "whole cloves", "smoked paprika"
        return words.contains(where: { spiceWords.contains(singular($0)) }) && words.count <= 3
            && !words.contains(where: { ["fresh", "chicken", "beef", "pork", "sauce", "paste"].contains($0) })
    }
    /// Condiments, sauces, broth, rice, dried pasta and canned tomatoes.
    static func isPantryBasic(_ words: [String]) -> Bool {
        let w = Set(words.map(singular))
        if w.contains("fresh") || w.contains("frozen") { return false }
        if !w.isDisjoint(with: condimentWords) { return true }
        if w.contains("mustard") && !w.contains("green") { return true }
        if w.contains("sauce"), !w.isDisjoint(with: ["hot", "soy", "fish", "oyster", "hoisin", "bbq", "barbecue", "teriyaki", "worcestershire", "tomato", "pizza", "marinara", "pasta", "enchilada", "sriracha", "chili", "steak", "taco", "buffalo"]) { return true }
        if w.contains("syrup") || (w.contains("honey") && words.count <= 2) { return true }
        if (w.contains("broth") || w.contains("stock") || w.contains("bouillon")), !w.contains("fish") || w.contains("chicken") { return true }
        if w.contains("rice"), w.isDisjoint(with: freshWords), w.isDisjoint(with: ["noodle", "paper", "cake", "cooked", "leftover", "wine", "vinegar", "flour"]) { return true }
        if !w.isDisjoint(with: pastaWords) { return true }
        if w.contains("tomato"), !w.isDisjoint(with: ["paste", "canned", "crushed", "puree", "sauce", "stewed"]) { return true }
        if w.contains("sesame") && w.contains("oil") { return true }
        if w.contains("breadcrumb") || w.contains("panko") || (w.contains("bread") && w.contains("crumb")) { return true }
        if w.contains("peanut") && w.contains("butter") { return true }
        return false
    }
    static let condimentWords: Set<String> = [
        "ketchup", "catsup", "mayo", "mayonnaise", "sriracha", "hoisin", "worcestershire", "soy", "tamari",
        "relish", "molasses", "gochujang", "harissa", "tahini", "miso", "cornmeal", "oat", "oatmeal", "cornstarch",
    ]
    static let pastaWords: Set<String> = [
        "pasta", "spaghetti", "penne", "rigatoni", "linguine", "fettuccine", "fettucine", "macaroni", "elbow", "ziti",
        "orzo", "farfalle", "rotini", "fusilli", "lasagna", "lasagne", "angel", "vermicelli", "couscous", "egg noodle", "shell",
    ]
    /// Produce, meat, fish, dairy and eggs: always worth buying, however little a recipe uses.
    static func isFresh(_ key: String) -> Bool {
        let w = Set(key.replacingOccurrences(of: "-", with: " ").split(separator: " ").map { singular(String($0)) })
        return !w.isDisjoint(with: freshWords)
    }
    static let freshWords: Set<String> = [
        "onion", "shallot", "scallion", "leek", "garlic", "ginger", "lemon", "lime", "orange", "zest", "cilantro", "parsley",
        "basil", "mint", "dill", "chive", "rosemary", "sage", "thyme", "jalapeno", "serrano", "chile", "pepper", "tomato",
        "carrot", "celery", "potato", "spinach", "lettuce", "cabbage", "kale", "broccoli", "mushroom", "zucchini", "squash",
        "avocado", "apple", "cucumber", "corn", "bean", "pea", "chicken", "beef", "pork", "turkey", "sausage", "bacon",
        "ham", "shrimp", "salmon", "fish", "steak", "butter", "cream", "milk", "yogurt", "cheese", "parmesan", "egg",
        "buttermilk", "tofu", "juice",
    ]
    static let groundMeats: Set<String> = ["beef", "pork", "turkey", "chicken", "lamb", "veal", "sausage", "bison", "meat"]
    static let spiceWords: Set<String> = [
        "cumin", "paprika", "cayenne", "oregano", "thyme", "cinnamon", "nutmeg", "turmeric", "coriander", "allspice",
        "cardamom", "fenugreek", "caraway", "saffron", "sumac", "masala", "mace", "anise", "fennel", "peppercorn",
        "marjoram", "tarragon", "savory", "za'atar", "msg",
    ]
    static let pantryNames: Set<String> = [
        "bay leaf", "bay leave", "bay leaves", "red pepper flake", "crushed red pepper", "italian seasoning",
        "sugar", "granulated sugar", "white sugar", "brown sugar", "light brown sugar", "dark brown sugar", "powdered sugar",
        "flour", "baking soda", "baking powder", "cornstarch", "corn starch", "vanilla", "vanilla extract",
        "sesame seed", "white sesame seed", "toasted sesame seed", "celery seed", "mustard seed", "cumin seed", "fennel seed",
        "dill weed", "dry mustard", "soy sauce", "low sodium soy sauce", "low-sodium soy sauce", "fish sauce", "hot sauce", "worcestershire sauce", "seasoned salt", "garlic salt", "celery salt", "onion salt", "lemon pepper",
    ]

    // MARK: Showing amounts

    static func describe(_ total: Double, unitKey: String) -> String {
        let parts = unitKey.split(separator: "|", maxSplits: 1).map(String.init)
        let unit = parts.first ?? "", size = parts.count > 1 ? parts[1] : ""
        var text: String
        switch unit {
        case "tsp":
            let cups = total / 48, quarters = cups * 4
            if total >= 48 || (total >= 12 && abs(quarters - quarters.rounded()) < 0.05) { text = amountText(cups) + " " + plural("cup", cups) }
            else if total >= 3 { text = amountText(total / 3) + " tbsp" }
            else { text = amountText(total) + " tsp" }
        case "oz":
            text = total >= 16 ? amountText(total / 16) + " lb" : amountText(total) + " oz"
        case "": text = amountText(total)
        default:
            text = amountText(total) + " " + (abbreviations.contains(unit) ? unit : plural(unit, total))
        }
        if !size.isEmpty { text += " (\(size))" }
        return text
    }

    static func amountText(_ v: Double, eighths: Bool = false) -> String {
        let step = eighths ? 8.0 : 4.0
        var r = (v * step).rounded() / step
        if r == 0 { r = v < 0.2 ? 1.0 / 8 : 1.0 / step }
        let whole = Int(r), frac = r - Double(whole)
        let fracText: String
        switch frac {
        case 0: fracText = ""
        case 0.125: fracText = "1/8"
        case 0.25: fracText = "1/4"
        case 0.375: fracText = "3/8"
        case 0.5: fracText = "1/2"
        case 0.625: fracText = "5/8"
        case 0.75: fracText = "3/4"
        case 0.875: fracText = "7/8"
        default: fracText = String(format: "%.2f", frac)
        }
        if whole == 0 { return fracText }
        return fracText.isEmpty ? "\(whole)" : "\(whole) \(fracText)"
    }

    static func plural(_ unit: String, _ n: Double) -> String {
        guard n > 1 else { return unit }
        if unit.hasSuffix("ch") || unit.hasSuffix("sh") || unit == "box" { return unit + "es" }
        if unit == "leaf" { return "leaves" }
        return unit + "s"
    }

    static func pickName(_ names: [String], plural: Bool, key: String) -> String {
        guard let first = names.first else { return key }
        if plural, !names.contains(where: { singular($0.split(separator: " ").last.map(String.init) ?? "") != ($0.split(separator: " ").last.map(String.init) ?? "") }) {
            let name = first
            if name.hasSuffix("s") || name.hasSuffix("y") || !(name.last?.isLetter ?? false) { return name }
            if name.hasSuffix("o") || name.hasSuffix("ch") || name.hasSuffix("sh") { return name + "es" }
            return name + "s"
        }
        if plural, let p = names.first(where: { singular($0.split(separator: " ").last.map(String.init) ?? "") != ($0.split(separator: " ").last.map(String.init) ?? "") }) { return p }
        if !plural, let s = names.first(where: { matchKey($0) == key && $0.split(separator: " ").last.map(String.init) == key.split(separator: " ").last.map(String.init) }) { return s }
        return first
    }

    static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func number(_ s: String) -> Double? {
        let mixed = s.split(separator: " ")
        if mixed.count == 2, let w = Double(mixed[0]), let f = number(String(mixed[1])) { return w + f }
        if s.contains("/") {
            let p = s.split(separator: "/"); if p.count == 2, let a = Double(p[0]), let b = Double(p[1]), b > 0 { return a / b }
            return nil
        }
        return Double(s)
    }

    static func normalizeSize(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: " ")
        t = t.replacingOccurrences(of: "  ", with: " ")
        if let m = t.firstMatch(of: #/^([\d.\/ ]+?)\s*([a-zA-Z.]+)$/#), let n = number(String(m.1).trimmingCharacters(in: .whitespaces)) {
            let u = units[String(m.2).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))] ?? String(m.2).lowercased()
            return sizeText(n, u)
        }
        return t
    }
    static func sizeText(_ n: Double, _ unit: String) -> String {
        let num = n == n.rounded() ? String(Int(n)) : String(format: "%g", n)
        return num + " " + unit
    }

    // MARK: Word lists

    static let fractions: [(String, String)] = [("½", "1/2"), ("¼", "1/4"), ("¾", "3/4"), ("⅓", "1/3"), ("⅔", "2/3"), ("⅛", "1/8"), ("⅜", "3/8"), ("⅝", "5/8"), ("⅞", "7/8"), ("⁄", "/")]

    static let units: [String: String] = [
        "tsp": "tsp", "tsps": "tsp", "teaspoon": "tsp", "teaspoons": "tsp",
        "tbsp": "tbsp", "tbsps": "tbsp", "tbs": "tbsp", "tbl": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp",
        "cup": "cup", "cups": "cup", "c": "cup",
        "oz": "oz", "ounce": "oz", "ounces": "oz",
        "lb": "lb", "lbs": "lb", "pound": "lb", "pounds": "lb",
        "g": "g", "gram": "g", "grams": "g", "kg": "kg", "ml": "ml", "l": "l", "liter": "l", "liters": "l",
        "pint": "pint", "pints": "pint", "pt": "pint", "quart": "quart", "quarts": "quart", "qt": "quart", "gallon": "gallon",
        "can": "can", "cans": "can", "jar": "jar", "jars": "jar", "bottle": "bottle", "bottles": "bottle",
        "package": "package", "packages": "package", "pkg": "package", "pkgs": "package", "pkg.": "package",
        "box": "box", "boxes": "box", "block": "block", "blocks": "block", "bag": "bag", "bags": "bag", "container": "container", "containers": "container",
        "envelope": "envelope", "envelopes": "envelope", "packet": "packet", "packets": "packet", "tube": "tube",
        "bunch": "bunch", "bunches": "bunch", "head": "head", "heads": "head",
        "clove": "clove", "cloves": "clove", "slice": "slice", "slices": "slice", "stalk": "stalk", "stalks": "stalk",
        "sprig": "sprig", "sprigs": "sprig", "stick": "stick", "sticks": "stick", "pinch": "pinch", "dash": "dash",
        "piece": "piece", "pieces": "piece", "sheet": "sheet", "sheets": "sheet", "loaf": "loaf", "handful": "handful",
    ]
    static let containers: Set<String> = ["block", "can", "jar", "bottle", "package", "box", "bag", "container", "envelope", "packet", "tube"]
    static let abbreviations: Set<String> = ["tsp", "tbsp", "oz", "lb", "g", "kg", "ml", "l"]
    // Units added together: (base unit, how many of the base one of these is)
    static let baseUnit: [String: (String, Double)] = [
        "tsp": ("tsp", 1), "tbsp": ("tsp", 3), "cup": ("tsp", 48), "pint": ("tsp", 96), "quart": ("tsp", 192),
        "oz": ("oz", 1), "lb": ("oz", 16),
    ]
    static let prepWords: Set<String> = [
        "chopped", "diced", "minced", "sliced", "grated", "shredded", "crushed", "cubed", "halved", "quartered",
        "finely", "thinly", "roughly", "coarsely", "freshly", "fresh", "beaten", "softened", "melted", "cooked",
        "uncooked", "peeled", "seeded", "deseeded", "trimmed", "rinsed", "drained", "packed", "divided", "large",
        "medium", "small", "about", "approximately", "optional", "very", "lightly", "well", "torn", "julienned",
        "room", "temperature", "each", "deveined", "cooled", "chilled", "good", "quality", "boiled", "warmed", "toasted", "cut", "into", "pieces", "a", "an", "x", "heaping", "scant", "extra-large",
    ]
    static let dropPhrases = [
        "to taste", "for serving", "to serve", "for garnish", "for the pan", "for frying", "as needed", "if desired",
        "at room temperature", "or to taste", "freshly ground", "(optional)", "optional",
    ]
    static let stapleWords: Set<String> = [
        "salt", "pepper", "black", "white", "kosher", "sea", "flaky", "table", "fine", "coarse", "ground", "and", "or",
        "oil", "olive", "extra", "virgin", "light", "vegetable", "canola", "neutral", "cooking", "spray", "nonstick",
        "non", "stick", "water", "cracked", "fresh", "freshly", "peanut", "avocado", "grapeseed", "salad", "cold", "warm", "hot", "boiling", "ice", "lukewarm", "tap", "&", "peppercorns",
    ]
    static let keepS: Set<String> = ["asparagus", "hummus", "couscous", "molasses", "swiss", "brussels", "grits", "oats", "chickpeas", "lentils", "peas", "greens", "noodles", "sprouts", "flakes", "chips", "crumbs", "panko", "beans", "herbs", "leaves", "tortillas", "chilies", "onions", "eggs", "apples", "tomatoes", "potatoes"]
    static let aliases: [String: String] = [
        "garlic clove": "garlic", "clove garlic": "garlic", "egg": "eggs", "scallion": "green onions", "green onion": "green onions",
        "onions": "onion", "eggs": "eggs", "tomatoes": "tomato", "potatoes": "potato", "apples": "apple", "tortillas": "tortilla",
        "chilies": "chili", "beans": "bean", "lentils": "lentils", "chickpeas": "chickpeas", "noodles": "noodles",
        "all-purpose flour": "flour", "all purpose flour": "flour", "unsalted butter": "butter", "salted butter": "butter",
        "garlic, minced": "garlic", "yellow onion": "onion", "white onion": "onion", "ginger root": "ginger",
        "parmesan": "parmesan cheese", "grated parmesan cheese": "parmesan cheese", "cilantro leaves": "cilantro",
        "fresh cilantro": "cilantro", "sour cream": "sour cream", "heavy whipping cream": "heavy cream",
    ]
}

// MARK: - Store sections
//
// The headings a shopping list is grouped under, shared by the Mac Shopping
// tab and the iPhone app so both sort every item the same way. The raw values
// are the category names saved on everyday items (regulars/{id}.category).

enum StoreSection: String, CaseIterable, Identifiable {
    case produce = "Produce"
    case meatSeafood = "Meat and seafood"
    case dairyEggs = "Dairy and eggs"
    case bakery = "Bakery"
    case pantry = "Pantry"
    case frozen = "Frozen"
    case snacks = "Snacks"
    case drinks = "Drinks"
    case household = "Household"
    case other = "Other"

    var id: String { rawValue }
    var title: String { rawValue }

    /// SF Symbol shown beside the heading.
    var symbol: String {
        switch self {
        case .produce: return "carrot"
        case .meatSeafood: return "fish"
        case .dairyEggs: return "cup.and.saucer"
        case .bakery: return "birthday.cake"
        case .pantry: return "cabinet"
        case .frozen: return "snowflake"
        case .snacks: return "popcorn"
        case .drinks: return "wineglass"
        case .household: return "house"
        case .other: return "basket"
        }
    }

    /// A saved category name ("Dairy and eggs"), or .other for anything unknown.
    init(category: String) { self = StoreSection(rawValue: category) ?? .other }
}

extension ShoppingList {
    /// Which store section an item belongs in, from its name or key
    /// ("2 lb chicken thighs", "chicken broth", "Bananas").
    /// Checked in order: frozen, household, drinks, then packaged/pantry
    /// wording (so "chicken broth" is Pantry, not Meat), snacks, dairy, meat,
    /// bakery, produce. Recipe items nothing matches go in Pantry.
    static func section(for name: String) -> StoreSection {
        let text = " " + name.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .components(separatedBy: CharacterSet.letters.union(.whitespaces).inverted).joined(separator: " ")
            + " "
        let words = Set(text.split(separator: " ").map { singular(String($0)) })
        func has(_ set: Set<String>) -> Bool { !words.isDisjoint(with: set) }
        func phrase(_ list: [String]) -> Bool { list.contains { text.contains(" " + $0 + " ") || text.contains(" " + $0 + "s ") } }

        if words.contains("frozen") { return .frozen }
        if has(sectionHousehold) || phrase(["paper towel", "toilet paper", "trash bag", "aluminum foil", "plastic wrap", "dish soap"]) { return .household }
        if has(sectionDrinks) { return .drinks }
        if phrase(["peanut butter", "coconut milk", "coconut cream", "cream of mushroom", "cream of chicken", "evaporated milk",
                   "condensed milk", "black pepper", "pepper flake", "red pepper flake", "bread crumb", "tomato paste", "tomato sauce"])
            || has(sectionPantry) || has(spiceWords) || pantryNames.contains(matchKey(name.lowercased())) { return .pantry }
        if has(sectionSnacks) { return .snacks }
        if phrase(["sour cream", "cream cheese", "half and half", "heavy cream", "whipping cream"]) || has(sectionDairy) { return .dairyEggs }
        if has(sectionMeat) { return .meatSeafood }
        if has(sectionBakery) || phrase(["english muffin"]) { return .bakery }
        if phrase(["green bean", "snap pea", "snow pea", "sweet potato", "bok choy"]) || has(sectionProduce) { return .produce }
        return .pantry
    }

    static let sectionHousehold: Set<String> = ["napkin", "towel", "tissue", "detergent", "soap", "sponge", "foil", "battery", "bleach", "shampoo", "toothpaste", "lightbulb", "ziploc"]
    static let sectionDrinks: Set<String> = ["wine", "beer", "soda", "seltzer", "coffee", "tea", "juice", "lemonade", "kombucha", "sake", "vodka", "rum", "bourbon", "whiskey", "brandy", "sherry", "claret"]
    static let sectionPantry: Set<String> = ["broth", "stock", "bouillon", "soup", "sauce", "paste", "canned", "can", "jar", "dried", "dry", "powder", "seasoning",
        "oil", "vinegar", "rice", "pasta", "noodle", "spaghetti", "penne", "linguine", "fettuccine", "macaroni", "orzo", "couscous", "quinoa",
        "flour", "sugar", "honey", "syrup", "molasses", "mustard", "ketchup", "mayonnaise", "mayo", "salsa", "relish", "pickle", "olive", "caper",
        "lentil", "chickpea", "beans", "oat", "oats", "cereal", "granola", "extract", "yeast", "cornmeal", "panko", "crumb", "salt", "spice",
        "sriracha", "hoisin", "gochujang", "tahini", "nut", "almond", "pecan", "walnut", "cashew", "peanut", "raisin", "chocolate", "cocoa",
        "gelatin", "jello", "pudding", "tuna", "sardine", "anchovy"]
    static let sectionSnacks: Set<String> = ["chip", "chips", "cracker", "cookie", "pretzel", "popcorn"]
    static let sectionDairy: Set<String> = ["milk", "butter", "cream", "yogurt", "cheese", "egg", "buttermilk", "parmesan", "mozzarella", "cheddar",
        "feta", "ricotta", "gruyere", "brie", "swiss", "provolone", "margarine", "creamer"]
    static let sectionMeat: Set<String> = ["chicken", "beef", "pork", "turkey", "sausage", "bacon", "ham", "lamb", "veal", "steak", "shrimp", "salmon",
        "fish", "cod", "tilapia", "halibut", "haddock", "scallop", "mussel", "clam", "crab", "lobster", "prosciutto", "chorizo", "kielbasa",
        "pepperoni", "salami", "mahi", "rib", "brisket", "roast", "meatball", "meat", "tenderloin", "chop", "thigh", "drumstick", "wing", "breast"]
    static let sectionBakery: Set<String> = ["bread", "roll", "bun", "baguette", "pita", "naan", "croissant", "bagel", "ciabatta", "tortilla", "loaf", "flatbread", "biscuit"]
    static let sectionProduce: Set<String> = freshWords.subtracting(["chicken", "beef", "pork", "turkey", "sausage", "bacon", "ham", "shrimp", "salmon",
        "fish", "steak", "butter", "cream", "milk", "yogurt", "cheese", "parmesan", "egg", "buttermilk", "juice", "bean", "pea"])
        .union(["banana", "berry", "strawberry", "blueberry", "raspberry", "grape", "pear", "peach", "mango", "pineapple", "melon", "watermelon",
                "arugula", "asparagus", "eggplant", "cauliflower", "radish", "beet", "sprout", "romaine", "herb", "lemongrass", "rhubarb",
                "cranberry", "cherry", "plum", "kiwi", "fruit", "salad", "greens"])
}
