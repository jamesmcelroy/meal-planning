import SwiftUI
import EventKit

// MARK: - Shared pieces

/// A recipe's photo, or a plain tile when it has none (or it won't load).
struct Thumb: View {
    let entry: RecipeEntry?
    var size: CGFloat = 52
    var body: some View {
        Group {
            if let url = entry?.photo?.url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
    private var placeholder: some View {
        ZStack {
            Color(.secondarySystemFill)
            Image(systemName: RecipeCategory.symbols[entry?.category ?? ""] ?? "fork.knife").foregroundStyle(.secondary)
        }
    }
}

/// Who is using the app, plus People, Calendars and Sign Out.
struct PersonMenu: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(AppModel.self) private var model
    @State private var showPeople = false
    @State private var showCalendars = false
    var body: some View {
        @Bindable var planner = planner
        Menu {
            Picker("I'm \(planner.currentUser ?? "…")", selection: Binding(get: { planner.currentUser ?? "" }, set: { planner.currentUser = $0 })) {
                ForEach(planner.members, id: \.self) { Text($0).tag($0) }
            }
            Divider()
            if planner.canSetMenu {
                Button("People in Family Dinners…", systemImage: "person.2") { showPeople = true }
            }
            Button("Calendars…", systemImage: "calendar") { showCalendars = true }
            Divider()
            Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { Task { await model.signOut() } }
        } label: {
            Label("Account", systemImage: "person.crop.circle")
        }
        .accessibilityValue(planner.currentUser ?? "No one chosen")
        .accessibilityInputLabels(["Account", "Person", planner.currentUser ?? "Account"])
        .sheet(isPresented: $showPeople) { NavigationStack { PeopleView() } }
        .sheet(isPresented: $showCalendars) {
            NavigationStack {
                CalendarsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCalendars = false } } }
            }
        }
    }
}

/// Asks who's using this iPhone the first time (like the website's name picker).
struct NamePickerView: View {
    @Environment(PlannerModel.self) private var planner
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(planner.members, id: \.self) { name in
                        Button(name) { planner.currentUser = name }
                    }
                } header: {
                    // The question is a wrapping heading, not the navigation title,
                    // which cuts off long text (and more so with larger text sizes).
                    Text("Who's using this iPhone?")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                } footer: {
                    Text("Your votes and ratings are saved under your name. You can switch later from the menu at the top.")
                }
            }
            .navigationTitle("Who Are You?")
        }
        .interactiveDismissDisabled()
    }
}

/// Tap-to-rate stars, 44 points each (approved custom control, Dec 17).
/// Tap the current number again to clear. Each star is its own named button so
/// VoiceOver and Voice Control ("Tap 4 stars") both work.
struct StarPicker: View {
    let stars: Int
    let onPick: (Int) -> Void
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 44
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { n in
                Button { onPick(n == stars ? 0 : n) } label: {
                    Image(systemName: n <= stars ? "star.fill" : "star")
                        .font(.title2).foregroundStyle(Color.star).frame(width: max(44, size), height: max(44, size))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(n) star\(n == 1 ? "" : "s")")
                .accessibilityInputLabels(["\(n) star\(n == 1 ? "" : "s")", "\(n) stars"])
                .accessibilityHint(n == stars ? "Clears your rating." : "")
                .accessibilityAddTraits(n == stars ? .isSelected : [])
            }
        }
    }
}

extension Color {
    /// Star orange that keeps 3:1 contrast or better on the list background in Light Mode
    /// (Apple's system orange is about 2.2:1 on white), and darker still with Increase Contrast.
    static let star = Color(uiColor: UIColor { t in
        if t.userInterfaceStyle == .dark { return t.accessibilityContrast == .high ? UIColor(red: 1, green: 0.72, blue: 0.35, alpha: 1) : .systemOrange }
        return t.accessibilityContrast == .high ? UIColor(red: 0.60, green: 0.29, blue: 0, alpha: 1) : UIColor(red: 0.76, green: 0.37, blue: 0, alpha: 1)
    })
    /// Timer text: same idea as the stars.
    static let timer = star
}

/// "★★★★☆", read aloud as "4 of 5 stars".
struct StarsText: View {
    let stars: Int
    var body: some View {
        Self.text(stars).accessibilityLabel("\(stars) of 5 stars")
    }
    /// Five star symbols in star orange, to join with other Text.
    static func text(_ stars: Int) -> Text {
        (1...5).reduce(Text("")) { t, n in t + Text(Image(systemName: n <= stars ? "star.fill" : "star")) }
            .foregroundStyle(Color.star)
    }
}

/// A gray detail line, with any star rating in it ("★★★★½") drawn as star symbols in star
/// orange (a real half star, not "½") and read by VoiceOver as "4.5 stars".
struct MetaText: View {
    let text: String
    private static let symbols: [Character: String] = ["★": "star.fill", "½": "star.leadinghalf.filled", "☆": "star"]
    var body: some View {
        var out = Text(""), run = ""
        for ch in text {
            if let name = Self.symbols[ch] {
                if !run.isEmpty { out = out + Text(run).foregroundStyle(Color.secondary); run = "" }
                out = out + Text(Image(systemName: name)).foregroundStyle(Color.star)
            } else { run.append(ch) }
        }
        if !run.isEmpty { out = out + Text(run).foregroundStyle(Color.secondary) }
        return out.accessibilityLabel(PlannerModel.spoken(text))
    }
}

/// A row that lays out side by side, or stacked at the largest text sizes so nothing is cut off.
struct AdaptiveStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content
    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) { content() }
        } else {
            HStack(spacing: spacing) { content() }
        }
    }
}

extension View {
    /// The small line under a large title (iOS 26 and later), like Mail's "Updated Just Now".
    @ViewBuilder func subtitle(_ text: String) -> some View {
        if #available(iOS 26.0, *) { self.navigationSubtitle(text) } else { self }
    }
}

struct RecipeRow: View {
    @Environment(PlannerModel.self) private var planner
    let entry: RecipeEntry
    var showCategory = false
    var subtitle: String?
    var body: some View {
        AdaptiveStack {
            Thumb(entry: entry)
            VStack(alignment: .leading, spacing: 2) {
                Text(planner.info[entry.file]?.name ?? entry.id).foregroundStyle(.primary)
                MetaText(text: subtitle ?? planner.meta(entry, category: showCategory)).font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Meal Plan

struct MealPlanView: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(CalendarService.self) private var cals
    @State private var pickingDay: String?
    @State private var rating: RateTarget?
    @State private var path = NavigationPath()

    var body: some View {
        @Bindable var planner = planner
        NavigationStack(path: $path) {
            List {
                if let e = planner.errorMessage { Section { Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) } }
                Section {
                    DatePicker("Week starting", selection: Binding(
                        get: { Day.date(planner.weekStart) ?? Date() },
                        set: { planner.weekStart = Day.key($0) }),
                               in: (Day.date(planner.earliestStart) ?? Date())..., displayedComponents: .date)
                    if planner.weekStart != Day.today {
                        Button("Start Today") { planner.weekStart = Day.today }
                    }
                }
                Section(planner.weekStart == Day.today ? "This week" : "Week of " + Day.short(planner.weekStart)) {
                    ForEach(planner.weekDays, id: \.self) { key in dayRow(key) }
                }
                if let id = planner.menu[Day.today], Day.isRatingTime, let e = planner.entry(id) {
                    Section("Rate tonight's dinner") { rateRow(e, key: Day.today) }
                }
                let recent = planner.rateableNights
                if !recent.isEmpty {
                    Section("Rate a recent night") {
                        ForEach(recent, id: \.self) { key in
                            if let id = planner.menu[key], let e = planner.entry(id) { rateRow(e, key: key) }
                        }
                    }
                }
                let earlier = planner.earlierNights
                if !earlier.isEmpty {
                    Section("Earlier dinners") {
                        ForEach(earlier, id: \.self) { key in
                            if let id = planner.menu[key], let e = planner.entry(id) {
                                NavigationLink(value: id) {
                                    RecipeRow(entry: e, subtitle: Day.short(key) + " · " + (planner.average(id).map(PlannerModel.starsText) ?? "Not yet rated"))
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Meal Plan")
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { PersonMenu() } }
            .refreshable { await planner.refresh(full: true); cals.reload() }
            .sheet(item: Binding(get: { pickingDay.map(DayTarget.init) }, set: { pickingDay = $0?.key })) { t in
                MealPicker(dateKey: t.key)
            }
            .sheet(item: $rating) { RateSheet(target: $0) }
        }
    }

    /// "Tonight · Soccer 5:30 PM", "Sat, Dec 20 · Basketball 6 PM"
    private func dayText(_ key: String) -> String {
        let day = key == Day.today ? "Tonight" : Day.short(key)
        let events = (cals.events[key] ?? []).prefix(2).map { "\($0.title ?? "Event") \(CalendarService.timeText($0))" }
        return ([day] + events).joined(separator: " · ")
    }

    @ViewBuilder private func dayRow(_ key: String) -> some View {
        if let id = planner.menu[key], let e = planner.entry(id) {
            NavigationLink(value: id) { RecipeRow(entry: e, subtitle: dayText(key)) }
                .swipeActions {
                    if planner.canSetMenu {
                        Button("Remove", systemImage: "minus.circle", role: .destructive) { Task { await planner.setMenu(key, nil) } }
                    }
                }
                .contextMenu {
                    if planner.canSetMenu {
                        Menu("Move To") {
                            ForEach(planner.weekDays.filter { $0 != key }, id: \.self) { to in
                                Button(Day.label(to) + (planner.menu[to].map { " (replaces \(planner.name($0)))" } ?? "")) {
                                    Task { await planner.move(from: key, to: to) }
                                }
                            }
                        }
                        Button("Change Dinner…", systemImage: "arrow.triangle.2.circlepath") { pickingDay = key }
                        Button("Remove from This Day", systemImage: "minus.circle", role: .destructive) { Task { await planner.setMenu(key, nil) } }
                    }
                }
                .accessibilityActions {
                    if planner.canSetMenu {
                        Button("Change Dinner") { pickingDay = key }
                        Button("Remove from This Day") { Task { await planner.setMenu(key, nil) } }
                    }
                }
        } else {
            AdaptiveStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Day.short(key))
                    let events = dayText(key).components(separatedBy: " · ").dropFirst()
                    if !events.isEmpty { Text(events.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary) }
                    if !planner.canSetMenu { Text("No dinner planned").font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if planner.canSetMenu {
                    Button("Add") { pickingDay = key }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Add dinner for \(Day.short(key))")
                        .accessibilityInputLabels(["Add", "Add \(Day.short(key))"])
                }
            }
        }
    }

    /// Figma 1d: a night you rated stays, with your stars and Change; one you haven't says so, with Rate.
    private func rateRow(_ e: RecipeEntry, key: String) -> some View {
        let name = planner.info[e.file]?.name ?? e.id
        let stars = planner.myStars(night: key)
        return AdaptiveStack {
            Thumb(entry: e, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Group {
                    if let stars {
                        (Text(Day.short(key) + " · ").foregroundStyle(.secondary) + StarsText.text(stars))
                            .accessibilityLabel(Day.short(key) + ", your rating, \(stars) star\(stars == 1 ? "" : "s")")
                    } else {
                        Text(Day.short(key) + " · Not rated yet").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(stars == nil ? "Rate" : "Change") { rating = RateTarget(id: e.id, dateKey: key, changing: stars != nil) }
                .buttonStyle(.borderless)
                .accessibilityLabel(stars == nil ? "Rate \(name)" : "Change your rating of \(name)")
                .accessibilityInputLabels(stars == nil ? ["Rate", "Rate \(name)"] : ["Change", "Change \(name)"])
        }
    }
}

struct DayTarget: Identifiable { let key: String; var id: String { key } }

/// Searchable list of dinners to put on a day: Up next first.
struct MealPicker: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    let dateKey: String
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty && !planner.upNext.isEmpty {
                    Section("Up next") { ForEach(planner.upNext) { row($0) } }
                }
                Section(search.isEmpty ? "Cooked and rated" : "Matches") { ForEach(results) { row($0) } }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search recipes")
            .navigationTitle(Day.label(dateKey))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
    private var results: [RecipeEntry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let pool = q.isEmpty ? planner.entries.filter { $0.status == "active" && !$0.partial }
                             : planner.entries.filter { (planner.info[$0.file]?.name.lowercased().contains(q) ?? false) }
        return pool.sorted { (planner.average($0.id) ?? 0, planner.info[$1.file]?.name ?? "") > (planner.average($1.id) ?? 0, planner.info[$0.file]?.name ?? "") }
    }
    private func row(_ e: RecipeEntry) -> some View {
        Button { Task { await planner.setMenu(dateKey, e.id); dismiss() } } label: { RecipeRow(entry: e, showCategory: true) }
    }
}

// MARK: - Vote

/// The point of the whole app: a few dinners from each category for everyone to vote on.
struct VoteView: View {
    @Environment(PlannerModel.self) private var planner
    @State private var page: [String: Int] = [:]    // category -> times "Show 5 Others" was tapped (this session only)

    var body: some View {
        NavigationStack {
            List {
                if let e = planner.errorMessage { Section { Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) } }
                if !planner.catalogLoaded && planner.info.isEmpty {
                    Section { HStack { ProgressView(); Text("Loading recipes…").foregroundStyle(.secondary) } }
                }
                ForEach(RecipeCategory.all, id: \.value) { cat in
                    let (visible, canSwap) = visibleRecipes(cat.value)
                    if !visible.isEmpty {
                        Section(cat.label) {
                            ForEach(visible) { e in VoteRow(entry: e) }
                            if canSwap {
                                Button("Show 5 Others") { page[cat.value, default: 0] += 1 }
                                    .accessibilityLabel("Show 5 other \(cat.label.lowercased()) dinners")
                                    .accessibilityInputLabels(["Show 5 Others", "Show 5 Others \(cat.label)"])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Vote")
            .subtitle("Week of " + Day.short(Day.mondayKey()) + " · tap the thumbs-up to vote")
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { PersonMenu() } }
            .refreshable { await planner.refresh(full: true) }
        }
    }

    /// Cooked-and-rated dinners first (most votes first), then untried ones by name.
    /// Voted dinners always stay; the rest show 5 at a time, and "Show 5 Others" swaps them.
    private func visibleRecipes(_ cat: String) -> ([RecipeEntry], Bool) {
        let votes = planner.votes
        let count = { (e: RecipeEntry) in votes[e.id]?.count ?? 0 }
        let proven = planner.entries.filter { $0.status == "active" && !$0.partial && $0.category == cat && planner.info[$0.file] != nil }
            .sorted { count($0) > count($1) }
        let untried = planner.entries.filter { $0.status == "unproven" && !$0.partial && $0.category == cat && planner.info[$0.file] != nil }
            .sorted { (planner.info[$0.file]?.name ?? "") < (planner.info[$1.file]?.name ?? "") }
        let pool = proven + untried
        let voted = pool.filter { count($0) > 0 }, rest = pool.filter { count($0) == 0 }
        if rest.count <= 5 { return (voted + rest, false) }
        let pages = (rest.count + 4) / 5
        let start = ((page[cat] ?? 0) % pages) * 5
        var shown = Array(rest[start..<min(start + 5, rest.count)])
        if shown.count < 5 { shown += rest.prefix(5 - shown.count) }
        return (voted + shown, true)
    }
}

struct VoteRow: View {
    @Environment(PlannerModel.self) private var planner
    let entry: RecipeEntry
    var body: some View {
        let names = planner.votes[entry.id] ?? []
        let mine = planner.currentUser.map(names.contains) ?? false
        let name = planner.info[entry.file]?.name ?? entry.id
        AdaptiveStack {
            NavigationLink(value: entry.id) {
                AdaptiveStack {
                    Thumb(entry: entry)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(names.isEmpty ? "No votes yet" : "\(names.count) vote\(names.count == 1 ? "" : "s") · " + names.joined(separator: ", "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        let others = [planner.otherAverageText(entry.id), planner.otherVotesText(entry.id)].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !others.isEmpty { Text(others).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button { Task { await planner.toggleVote(entry.id) } } label: {
                Image(systemName: mine ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.title2).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(mine ? "Remove your vote for \(name)" : "Vote for \(name)")
            .accessibilityInputLabels(mine ? ["Unvote", "Remove vote \(name)"] : ["Vote", "Vote \(name)"])
            .accessibilityAddTraits(mine ? .isSelected : [])
        }
    }
}

// MARK: - Recipes

struct RecipesView: View {
    @Environment(PlannerModel.self) private var planner
    @State private var search = ""
    @AppStorage("recipes.category") private var category = ""
    @AppStorage("recipes.temp") private var temp = ""
    @AppStorage("recipes.status") private var status = ""
    @AppStorage("recipes.tag") private var tag = ""
    @AppStorage("recipes.sort") private var sort = "name"
    @State private var adding = false

    static let sorts = [("name", "Name"), ("rating", "Highest Rated"), ("recent", "Recently Added")]

    var body: some View {
        let list = results
        NavigationStack {
            List {
                ForEach(list) { e in NavigationLink(value: e.id) { RecipeRow(entry: e, subtitle: planner.listMeta(e)) } }
                if list.isEmpty && planner.catalogLoaded {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, prompt: "Search")
            .navigationTitle("Recipes")
            .subtitle("\(list.count) recipes · sorted by " + (Self.sorts.first { $0.0 == sort }?.1 ?? "Name") + (filtering ? " · filtered" : ""))
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .refreshable { await planner.refresh(full: true) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort By", selection: $sort) {
                            ForEach(Self.sorts, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        Section("Filter") {
                            Picker("Category", selection: $category) {
                                Text("All").tag("")
                                ForEach(RecipeCategory.all, id: \.value) { Text($0.label).tag($0.value) }
                            }.pickerStyle(.menu)
                            Picker("Hot or Cold", selection: $temp) {
                                Text("Either").tag("")
                                ForEach(RecipeCategory.temps, id: \.value) { Text($0.label).tag($0.value) }
                            }.pickerStyle(.menu)
                            Picker("Status", selection: $status) {
                                Text("Any").tag("")
                                ForEach(RecipeCategory.statuses, id: \.value) { Text($0.label).tag($0.value) }
                            }.pickerStyle(.menu)
                            Picker("Style", selection: $tag) {
                                Text("Any").tag("")
                                ForEach(RecipeCategory.tags, id: \.value) { Text($0.label).tag($0.value) }
                            }.pickerStyle(.menu)
                        }
                        if filtering {
                            Button("Clear Filters", systemImage: "xmark.circle") { category = ""; temp = ""; status = ""; tag = "" }
                        }
                    } label: {
                        Label("Filter and Sort", systemImage: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityValue(filtering ? "Filters on" : "")
                    .accessibilityInputLabels(["Filter", "Sort", "Filter and Sort"])
                    Button("Add a Recipe", systemImage: "plus") { adding = true }
                        .accessibilityInputLabels(["Add", "Add a Recipe"])
                }
            }
            .sheet(isPresented: $adding) { AddRecipeSheet() }
        }
    }

    private var filtering: Bool { !(category + temp + status + tag).isEmpty }

    private var results: [RecipeEntry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = planner.entries.filter { e in
            guard let r = planner.info[e.file] else { return false }
            if e.status == "candidate" && planner.removed.contains(e.id) { return false }
            let handwrittenOnly = status == "handwritten"
            if q.isEmpty && e.partial && !handwrittenOnly { return false }
            if handwrittenOnly ? !e.handwritten : (!status.isEmpty && e.status != status) { return false }
            if !category.isEmpty && e.category != category { return false }
            if !temp.isEmpty && e.temp != temp { return false }
            if !tag.isEmpty && !e.tags.contains(tag) { return false }
            if q.isEmpty { return true }
            let text = ([r.name, r.description, r.ingredients.joined(separator: " "), e.category, e.temp] + e.tags).joined(separator: " ").lowercased()
            return text.contains(q)
        }
        let name = { (e: RecipeEntry) in planner.info[e.file]?.name ?? "" }
        switch sort {
        case "rating": return list.sorted { (planner.average($0.id) ?? -1, name($1)) > (planner.average($1.id) ?? -1, name($0)) }
        // recipes.json lists newer recipes last; recipes added in an app come first, newest first.
        case "recent": return list.sorted { ($0.order, $0.addedAt ?? "") > ($1.order, $1.addedAt ?? "") }
        default: return list.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
        }
    }
}

// MARK: - Recipe

struct RecipeDetailView: View {
    @Environment(PlannerModel.self) private var planner
    let id: String
    @State private var note = ""
    @State private var noteLoaded = false
    @State private var confirmDay: String?
    @State private var confirmDelete = false
    @State private var cooking = false
    @State private var editing = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        let e = planner.entry(id)
        let r = planner.recipe(id)
        List {
            if let pages = r?.scans, pages.count > 1 {
                // A hand-written recipe with more than one scanned page: swipe between them, in order,
                // like Photos, with page dots (VoiceOver: three-finger swipe).
                Section {
                    ScanPages(pages: pages, name: r?.name ?? "the recipe")
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text("\(pages.count) pages · swipe to see each one")
                }
            } else if let photo = e?.photo, let url = photo.url {
                Section {
                    AsyncImage(url: url) { phase in
                        if let img = phase.image { img.resizable().scaledToFill() }
                        else if phase.error != nil { Label("No picture available", systemImage: "photo").foregroundStyle(.secondary) }
                        else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 260)
                    .clipped()
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel(photo.scan == true ? "Photo of the hand-written recipe card, written out below" : "Photo of \(r?.name ?? "the dinner")")
                } footer: {
                    if let credit = photo.credit {
                        if let link = photo.link, let u = URL(string: link) { Link("Photo: " + credit, destination: u) } else { Text("Photo: " + credit) }
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r?.name ?? id).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let e { MetaText(text: planner.meta(e, category: true)) }
                    if let d = r?.shownDescription, !d.isEmpty { Text(d).padding(.top, 4) }
                }
            }
            if let r, !(r.ingredients.isEmpty && r.steps.isEmpty) {
                Section {
                    Button { cooking = true } label: {
                        Label("Start Cooking", systemImage: "frying.pan").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            Section("You") {
                LabeledContent("My rating") {
                    StarPicker(stars: planner.mine(id)?.stars ?? 0) { n in Task { await planner.rate(id, stars: n, comment: nil) } }
                }
                if let s = planner.mine(id)?.stars, let t = RatingScale.text[s] {
                    Text(t).font(.subheadline).foregroundStyle(.secondary)
                }
                LabeledContent("My note") {
                    TextField("My note", text: $note, prompt: Text("Add a note"), axis: .vertical)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1...5)
                        .focused($noteFocused)
                        .onSubmit(saveNote)
                }
            }
            Section("Plan") {
                if planner.canSetMenu {
                    Picker("Plan for a Day", selection: Binding(
                        get: { planner.weekDays.first { planner.menu[$0] == id } ?? "" },
                        set: { key in
                            guard !key.isEmpty else { return }
                            if let cur = planner.menu[key], cur != id { confirmDay = key } else { Task { await planner.setMenu(key, id) } }
                        })) {
                        Text("Choose").tag("")
                        ForEach(planner.weekDays, id: \.self) { key in
                            Text(Day.label(key) + (planner.menu[key].map { $0 == id ? "" : " (\(planner.name($0)))" } ?? "")).tag(key)
                        }
                    }
                }
                Toggle("Up Next", isOn: Binding(get: { planner.queue[id] != nil }, set: { _ in Task { await planner.toggleUpNext(id) } }))
            }
            if let r, !r.ingredients.isEmpty {
                Section("Ingredients" + (r.servings.map { " · " + $0 } ?? "")) {
                    ForEach(Array(r.ingredients.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            if let r, !r.steps.isEmpty {
                Section("Steps") {
                    ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                        VStack(alignment: .leading, spacing: 2) {
                            if let n = s.name, n != s.text { Text("\(i + 1). \(n)").font(.headline) }
                            Text(s.name == nil || s.name == s.text ? "\(i + 1). \(s.text)" : s.text)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if planner.recipe(id)?.notes != nil || !(planner.familyNotes[id] ?? []).isEmpty {
                Section("Notes") { NotesRows(id: id) }
            }
            let mine = planner.myRatings(id).filter { $0.0 != planner.currentUser }
            let others = planner.otherRatings(id)
            if !mine.isEmpty || !others.isEmpty {
                Section("Ratings") {
                    ForEach(mine + others, id: \.0) { name, rating in
                        VStack(alignment: .leading, spacing: 2) {
                            AdaptiveStack {
                                Text(name)
                                if !planner.members.contains(name), !planner.householdTitle(of: name).isEmpty {
                                    Text(planner.householdTitle(of: name)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if let s = rating.stars { StarsText(stars: s) }
                            }
                            if !rating.comment.isEmpty { Text(rating.comment).font(.subheadline).foregroundStyle(.secondary) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            // Figma 4c: no link to the web page (Share still sends it); added recipes keep their original.
            if let e, e.added {
                Section {
                    if let u = e.url.flatMap(URL.init(string:)) { Link("Open the Original Recipe", destination: u) }
                    Text("Added by \(e.addedBy ?? "someone")" + (e.household == planner.household.id ? "" : " in \(e.household?.uppercased() ?? "another app")"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(r?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let u = shareURL { ShareLink("Share", item: u) }
                    if let e, e.added, e.household == planner.household.id {
                        Button("Edit", systemImage: "pencil") { editing = true }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                .accessibilityInputLabels(["More"])
            }
        }
        .onAppear { if !noteLoaded { note = planner.mine(id)?.comment ?? ""; noteLoaded = true } }
        .onChange(of: noteFocused) { _, focused in if !focused { saveNote() } }
        .onDisappear { saveNote() }
        .fullScreenCover(isPresented: $cooking) { CookingView(id: id) }
        .sheet(isPresented: $editing) { if let e { AddRecipeSheet(editing: e) } }
        .alert("Replace \(confirmDay.map { Day.label($0) } ?? "")'s dinner?", isPresented: Binding(get: { confirmDay != nil }, set: { if !$0 { confirmDay = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Replace") { if let k = confirmDay { Task { await planner.setMenu(k, id) } } }
        } message: {
            Text("It's \(confirmDay.flatMap { planner.menu[$0] }.map(planner.name) ?? "something else") now.")
        }
        .confirmationDialog("Delete this recipe from every app?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Recipe", role: .destructive) { if let e { Task { await planner.deleteRecipe(e) } } }
        }
    }

    private var pageURL: URL? {
        guard let e = planner.entry(id), !e.added else { return nil }
        return URL(string: e.file, relativeTo: Config.site)?.absoluteURL
    }
    private var shareURL: URL? { pageURL ?? planner.entry(id)?.url.flatMap(URL.init(string:)) }

    private func saveNote() {
        guard noteLoaded else { return }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != (planner.mine(id)?.comment ?? "") else { return }
        Task { await planner.rate(id, stars: nil, comment: text) }
    }
}

/// The scanned pages of a hand-written recipe, swiped through one at a time.
struct ScanPages: View {
    let pages: [String]
    let name: String
    @State private var page = 0
    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(pages.enumerated()), id: \.offset) { i, src in
                AsyncImage(url: URL(string: src, relativeTo: Config.site)?.absoluteURL) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() }
                    else if phase.error != nil { Label("Couldn't load this page", systemImage: "photo").foregroundStyle(.secondary) }
                    else { ProgressView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .tag(i)
                .accessibilityLabel("Hand-written recipe card for \(name), page \(i + 1) of \(pages.count), written out below")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .frame(height: 260)
    }
}

// MARK: - Notes

/// The rows of a Notes section (Figma 4c, 7c to 7j): the recipe's own note first ("From the recipe",
/// links open in Safari), then the family's notes, oldest first ("Mom · Dec 10"). Only your own
/// notes show Edit. With `canAdd`, an Add a Note row ends the section.
struct NotesRows: View {
    @Environment(PlannerModel.self) private var planner
    let id: String
    var canAdd = false
    @State private var adding = false
    @State private var editing: FamilyNote?

    var body: some View {
        if let n = planner.recipe(id)?.notes {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.attributed(n))
                Text("From the recipe").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        ForEach(planner.familyNotes[id] ?? []) { note in
            if note.author == planner.currentUser {
                Button { editing = note } label: {
                    HStack(spacing: 8) {
                        noteText(note)
                        Spacer(minLength: 0)
                        Text("Edit").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(note.text + ". " + note.byline.replacingOccurrences(of: " · ", with: ", "))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Edit your note.")
                .accessibilityInputLabels(["Edit", "Edit note"])
                .sheet(isPresented: Binding(get: { editing?.id == note.id }, set: { if !$0 { editing = nil } })) {
                    NoteSheet(recipeID: id, note: note)
                }
            } else {
                noteText(note).accessibilityElement(children: .combine)
            }
        }
        if canAdd {
            Button("Add a Note") { adding = true }
                .accessibilityInputLabels(["Add a Note", "Add Note", "Note"])
                .sheet(isPresented: $adding) { NoteSheet(recipeID: id) }
        }
    }

    private func noteText(_ note: FamilyNote) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(note.text)
            Text(note.byline).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    static func attributed(_ markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
    }
}

/// Add a Note and Edit Note (Figma 7e, 7j-2): a multi-line field with the system keyboard (and its
/// Dictation mic), Done as a checkmark, and for your own note a Delete Note button that asks first.
struct NoteSheet: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    let recipeID: String
    var note: FamilyNote? = nil
    @State private var text = ""
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var failed = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Note", text: $text, axis: .vertical)
                        .lineLimit(3...12)
                        .focused($focused)
                }
                .listRowBackground(Color.clear)
                if failed {
                    Section { Label("Couldn't save the note. Check your internet connection and try again.", systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                if note != nil {
                    Section {
                        Button("Delete Note", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(note == nil ? "Add a Note" : "Edit Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", action: save)
                        .accessibilityInputLabels(["Done", "Save"])
                        .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) {
                    guard let note else { return }
                    Task { _ = await planner.deleteNote(note); dismiss() }
                }
            } message: {
                Text("It's removed from every app.")
            }
            .onAppear { text = note?.text ?? ""; focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        saving = true
        Task {
            let ok: Bool
            if let note { ok = await planner.updateNote(note, text: text) } else { ok = await planner.addNote(recipeID, text: text) }
            saving = false
            if ok { dismiss() } else { failed = true }
        }
    }
}

// MARK: - Rating a dinner

struct RateTarget: Identifiable { let id: String; let dateKey: String; var changing = false }

struct RateSheet: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    let target: RateTarget
    @State private var stars = 0
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Rating") { StarPicker(stars: stars) { stars = $0 } }
                    Text(stars > 0 ? (RatingScale.text[stars] ?? "") : "Tap a star to rate. Tap it again to clear.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } footer: {
                    Text("\(Day.short(target.dateKey)) · rating as \(planner.currentUser ?? "")")
                }
                Section {
                    TextField("Note for the family (optional)", text: $note, axis: .vertical).lineLimit(2...6)
                }
            }
            // Figma 1e: changing a rating is titled with just the dinner's name.
            .navigationTitle(target.changing ? planner.name(target.id) : "Rate \(planner.name(target.id))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        Task { await planner.rate(target.id, stars: stars, comment: note.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
                    }
                    .accessibilityInputLabels(["Done", "Save"])
                    .disabled(stars == 0 && note.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                stars = planner.mine(target.id)?.stars ?? 0
                note = planner.mine(target.id)?.comment ?? ""
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Adding a recipe

struct AddRecipeSheet: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    /// A recipe added in this app, to change instead of adding a new one.
    var editing: RecipeEntry? = nil
    @State private var name = ""
    @State private var category = ""
    @State private var minutes = ""
    @State private var url = ""
    @State private var ingredients = ""
    @State private var steps = ""
    @State private var notes = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Category", selection: $category) {
                        Text("Choose…").tag("")
                        ForEach(RecipeCategory.all, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    TextField("Minutes (optional)", text: $minutes).keyboardType(.numberPad)
                    TextField("Link to the recipe (optional)", text: $url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: {
                    Text("It shows up in every app: Family Dinners, GMP and BMP.")
                }
                Section("Ingredients, one per line") { TextField("Optional", text: $ingredients, axis: .vertical).lineLimit(3...12) }
                Section("Steps, one per line") { TextField("Optional", text: $steps, axis: .vertical).lineLimit(3...12) }
                Section("Notes") { TextField("Optional", text: $notes, axis: .vertical).lineLimit(2...6) }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(editing == nil ? "Add a Recipe" : "Edit Recipe")
            .onAppear(perform: load)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(saving) }
            }
        }
    }

    private func load() {
        guard let id = editing?.docID, name.isEmpty, let r = planner.shared[id] else { return }
        name = r["name"] as? String ?? ""
        category = r["category"] as? String ?? ""
        minutes = (r["minutes"] as? Int).map(String.init) ?? ""
        url = r["url"] as? String ?? ""
        ingredients = (r["ingredients"] as? [String] ?? []).joined(separator: "\n")
        steps = (r["steps"] as? [String] ?? []).joined(separator: "\n")
        notes = r["notes"] as? String ?? ""
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = url.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { error = "Give the recipe a name."; return }
        if category.isEmpty { error = "Pick a category."; return }
        if !u.isEmpty && !u.lowercased().hasPrefix("https://") { error = "The link should start with https://"; return }
        saving = true
        Task {
            if await planner.addRecipe(name: String(n.prefix(120)), category: category, minutes: Int(minutes), url: u,
                                       ingredients: ingredients, steps: steps, notes: notes, replacing: editing?.docID) {
                dismiss()
            } else {
                error = "Couldn't save it. Check your internet connection and try again."
            }
            saving = false
        }
    }
}

// MARK: - People

struct PeopleView: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var error: String?
    @State private var toRemove: String?

    var body: some View {
        let p = planner.myPeople
        List {
            Section {
                ForEach(p.members, id: \.self) { name in
                    let isOwner = name == planner.household.owner
                    Toggle(isOn: Binding(
                        get: { p.menuSetters.contains(name) },
                        set: { on in Task { await planner.savePeople(members: p.members, setters: on ? p.menuSetters + [name] : p.menuSetters.filter { $0 != name }) } })) {
                        VStack(alignment: .leading) {
                            Text(name)
                            Text([isOwner ? "Owner" : nil, name == planner.currentUser ? "You" : nil, "Sets menu"].compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isOwner || !planner.isOwner)
                    .swipeActions {
                        if !isOwner && name != planner.currentUser {
                            Button("Remove", role: .destructive) { toRemove = name }
                        }
                    }
                }
            } footer: {
                Text((planner.isOwner ? "You can choose who else sets the menu. " : "Only \(planner.household.owner) can choose who sets the menu. ")
                     + "Swipe left to remove someone: their ratings, notes and past votes stay. To move someone to another app, remove them here and add them there.")
            }
            Section {
                HStack {
                    TextField("Add a person", text: $newName).textInputAutocapitalization(.words).onSubmit(add)
                    Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("People in Family Dinners")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .confirmationDialog("Remove \(toRemove ?? "")? Their ratings and notes stay.", isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let n = toRemove { Task { await planner.savePeople(members: p.members.filter { $0 != n }, setters: p.menuSetters.filter { $0 != n }) } }
            }
        }
    }

    private func add() {
        let p = planner.myPeople
        let name = newName.trimmingCharacters(in: .whitespaces).split(separator: " ").joined(separator: " ")
        error = nil
        guard !name.isEmpty else { error = "Type a name first."; return }
        guard name.range(of: #"^\p{L}[\p{L} .'-]{0,29}$"#, options: .regularExpression) != nil else {
            error = "Use letters, spaces, periods, apostrophes or hyphens (30 at most)."; return
        }
        guard !p.members.contains(where: { $0.lowercased() == name.lowercased() }) else { error = "\(name) is already here."; return }
        guard p.members.count < 12 else { error = "An app can have 12 people at most."; return }
        newName = ""
        Task { await planner.savePeople(members: p.members + [name], setters: p.menuSetters) }
    }
}
