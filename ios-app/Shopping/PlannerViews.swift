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
            Picker("I'm", selection: Binding(get: { planner.currentUser ?? "" }, set: { planner.currentUser = $0 })) {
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
            Label(planner.currentUser ?? "Who's this?", systemImage: "person.crop.circle").labelStyle(.titleAndIcon)
        }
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
                } footer: {
                    Text("Your votes and ratings are saved under your name. You can switch later from the menu at the top.")
                }
            }
            .navigationTitle("Who's using this iPhone?")
        }
        .interactiveDismissDisabled()
    }
}

/// Tap-to-rate stars, 44 points each.
struct StarPicker: View {
    let stars: Int
    let onPick: (Int) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { n in
                Button { onPick(n) } label: {
                    Image(systemName: n <= stars ? "star.fill" : "star")
                        .font(.title2).foregroundStyle(.orange).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(n) star\(n == 1 ? "" : "s")")
                .accessibilityAddTraits(n == stars ? .isSelected : [])
            }
        }
    }
}

struct RecipeRow: View {
    @Environment(PlannerModel.self) private var planner
    let entry: RecipeEntry
    var showCategory = false
    var subtitle: String?
    var body: some View {
        HStack(spacing: 12) {
            Thumb(entry: entry)
            VStack(alignment: .leading, spacing: 2) {
                Text(planner.info[entry.file]?.name ?? entry.id).foregroundStyle(.primary)
                Text(subtitle ?? planner.meta(entry, category: showCategory)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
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
                if let e = planner.errorMessage { Section { Text(e).font(.footnote).foregroundStyle(.red) } }
                Section {
                    ForEach(planner.weekDays, id: \.self) { key in dayRow(key) }
                } header: {
                    HStack {
                        Text(planner.weekStart == Day.today ? "This week" : "Week of " + Day.short(planner.weekStart))
                        Spacer()
                        DatePicker("Start", selection: Binding(
                            get: { Day.date(planner.weekStart) ?? Date() },
                            set: { planner.weekStart = Day.key($0) }),
                                   in: (Day.date(planner.earliestStart) ?? Date())..., displayedComponents: .date)
                            .labelsHidden()
                            .textCase(nil)
                        if planner.weekStart != Day.today {
                            Button("Today") { planner.weekStart = Day.today }.textCase(nil).font(.subheadline)
                        }
                    }
                }
                if let id = planner.menu[Day.today], Day.isRatingTime, let e = planner.entry(id) {
                    Section("Rate tonight's dinner") {
                        rateRow(e, key: Day.today)
                    }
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
                            if let id = planner.menu[key] {
                                NavigationLink(value: id) {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(planner.name(id))
                                            Text(Day.short(key)).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(planner.average(id).map { "★ " + String(format: "%.1f", $0) } ?? "Not yet rated")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Meal Plan")
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .toolbar { ToolbarItem(placement: .topBarLeading) { PersonMenu() } }
            .refreshable { await planner.refresh(full: true); cals.reload() }
            .sheet(item: Binding(get: { pickingDay.map(DayTarget.init) }, set: { pickingDay = $0?.key })) { t in
                MealPicker(dateKey: t.key)
            }
            .sheet(item: $rating) { RateSheet(target: $0) }
        }
    }

    @ViewBuilder private func dayRow(_ key: String) -> some View {
        let events = cals.events[key] ?? []
        if let id = planner.menu[key], let e = planner.entry(id) {
            NavigationLink(value: id) {
                HStack(alignment: .top, spacing: 12) {
                    Thumb(entry: e, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Day.label(key)).font(.footnote).foregroundStyle(key == Day.today ? Color.accentColor : .secondary)
                        Text(planner.info[e.file]?.name ?? id)
                        Text(planner.meta(e)).font(.subheadline).foregroundStyle(.secondary)
                        EventLines(events: events)
                    }
                }
            }
            .swipeActions {
                if planner.canSetMenu {
                    Button("Remove", role: .destructive) { Task { await planner.setMenu(key, nil) } }
                }
            }
            .contextMenu {
                if planner.canSetMenu {
                    Menu("Move To") {
                        ForEach(planner.weekDays.filter { $0 != key }, id: \.self) { to in
                            Button(Day.label(to) + (planner.menu[to].map { " (replace \(planner.name($0)))" } ?? "")) {
                                Task { await planner.move(from: key, to: to) }
                            }
                        }
                    }
                    Button("Change Dinner…", systemImage: "arrow.triangle.2.circlepath") { pickingDay = key }
                    Button("Remove from This Day", systemImage: "minus.circle", role: .destructive) { Task { await planner.setMenu(key, nil) } }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                Color.clear.frame(width: 44, height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Day.label(key)).font(.footnote).foregroundStyle(key == Day.today ? Color.accentColor : .secondary)
                    if planner.canSetMenu {
                        Button("Add Dinner…") { pickingDay = key }.buttonStyle(.borderless)
                    } else {
                        Text("Not set").foregroundStyle(.secondary)
                    }
                    EventLines(events: events)
                }
            }
        }
    }

    private func rateRow(_ e: RecipeEntry, key: String) -> some View {
        Button { rating = RateTarget(id: e.id, dateKey: key) } label: {
            HStack(spacing: 12) {
                Thumb(entry: e, size: 44)
                VStack(alignment: .leading) {
                    Text(planner.info[e.file]?.name ?? e.id).foregroundStyle(.primary)
                    Text(Day.short(key)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                let s = planner.mine(e.id)?.stars ?? 0
                Text(String(repeating: "★", count: s) + String(repeating: "☆", count: 5 - s)).foregroundStyle(.orange)
            }
        }
    }
}

struct DayTarget: Identifiable { let key: String; var id: String { key } }

struct EventLines: View {
    let events: [EKEvent]
    var body: some View {
        ForEach(events.prefix(3), id: \.eventIdentifier) { e in
            HStack(spacing: 6) {
                Circle().fill(Color(cgColor: e.calendar.cgColor)).frame(width: 8, height: 8)
                Text("\(e.title ?? "Event") · \(CalendarService.timeText(e))").font(.footnote).foregroundStyle(.secondary)
            }
        }
        if events.count > 3 { Text("+\(events.count - 3) more").font(.footnote).foregroundStyle(.secondary) }
    }
}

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
                Section(search.isEmpty ? "Cooked & rated" : "Matches") { ForEach(results) { row($0) } }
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
                Section {
                    Text("Vote for what you'd like this week. Your votes help pick the menu.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let e = planner.errorMessage { Section { Text(e).font(.footnote).foregroundStyle(.red) } }
                if !planner.catalogLoaded && planner.info.isEmpty {
                    Section { HStack { ProgressView(); Text("Loading recipes…").foregroundStyle(.secondary) } }
                }
                ForEach(RecipeCategory.all, id: \.value) { cat in
                    let (visible, canSwap) = visibleRecipes(cat.value)
                    if !visible.isEmpty {
                        Section {
                            ForEach(visible) { e in VoteRow(entry: e) }
                            if canSwap {
                                Button { page[cat.value, default: 0] += 1 } label: {
                                    Label("Show 5 Others", systemImage: "arrow.clockwise")
                                }
                            }
                        } header: {
                            Label(cat.label, systemImage: RecipeCategory.symbols[cat.value] ?? "fork.knife")
                        }
                    }
                }
            }
            .navigationTitle("Vote")
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .toolbar { ToolbarItem(placement: .topBarLeading) { PersonMenu() } }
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
        HStack(spacing: 12) {
            NavigationLink(value: entry.id) {
                HStack(spacing: 12) {
                    Thumb(entry: entry)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(planner.info[entry.file]?.name ?? entry.id)
                        Text(planner.meta(entry)).font(.subheadline).foregroundStyle(.secondary)
                        let others = [planner.otherAverageText(entry.id), planner.otherVotesText(entry.id)].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !others.isEmpty { Text(others).font(.footnote).foregroundStyle(.indigo) }
                        if !names.isEmpty { Text(names.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
            VStack(spacing: 0) {
                Button { Task { await planner.toggleVote(entry.id) } } label: {
                    Image(systemName: mine ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(mine ? "Remove your vote" : "Vote for this")
                Text("\(names.count)").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("\(names.count) votes")
            }
        }
    }
}

// MARK: - Recipes

struct RecipesView: View {
    @Environment(PlannerModel.self) private var planner
    @State private var search = ""
    @State private var category = ""
    @State private var temp = ""
    @State private var status = ""
    @State private var tag = ""
    @State private var sort = "rating"
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty && !filtering && !planner.upNext.isEmpty {
                    Section("Up next") {
                        ForEach(planner.upNext) { e in
                            NavigationLink(value: e.id) {
                                RecipeRow(entry: e, subtitle: [RecipeCategory.label(e.category), planner.queue[e.id].map { "added by \($0.addedBy)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            }
                        }
                    }
                }
                let list = results
                Section((search.isEmpty && !filtering ? "All recipes" : "Results") + " (\(list.count))") {
                    ForEach(list) { e in NavigationLink(value: e.id) { RecipeRow(entry: e, showCategory: true) } }
                }
            }
            .searchable(text: $search, prompt: "Search \(planner.entries.count) recipes")
            .navigationTitle("Recipes")
            .navigationDestination(for: String.self) { RecipeDetailView(id: $0) }
            .refreshable { await planner.refresh(full: true) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { PersonMenu() }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $sort) {
                            Text("Highest Rated").tag("rating"); Text("Name").tag("name"); Text("Quickest to Cook").tag("quickest")
                        }
                        Picker("Category", selection: $category) {
                            Text("All Categories").tag("")
                            ForEach(RecipeCategory.all, id: \.value) { Text($0.label).tag($0.value) }
                        }.pickerStyle(.menu)
                        Picker("Hot or Cold", selection: $temp) {
                            Text("Hot or Cold").tag("")
                            ForEach(RecipeCategory.temps, id: \.value) { Text($0.label).tag($0.value) }
                        }.pickerStyle(.menu)
                        Picker("Status", selection: $status) {
                            Text("Any Status").tag("")
                            ForEach(RecipeCategory.statuses, id: \.value) { Text($0.label).tag($0.value) }
                        }.pickerStyle(.menu)
                        Picker("Style", selection: $tag) {
                            Text("Any Style").tag("")
                            ForEach(RecipeCategory.tags, id: \.value) { Text($0.label).tag($0.value) }
                        }.pickerStyle(.menu)
                        if filtering {
                            Button("Clear Filters", systemImage: "xmark.circle") { category = ""; temp = ""; status = ""; tag = "" }
                        }
                    } label: {
                        Label("Filter and Sort", systemImage: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                    Button("Add a Recipe", systemImage: "plus") { adding = true }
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
        case "name": return list.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
        case "quickest": return list.sorted { (planner.info[$0.file]?.minutes ?? 99999, name($0)) < (planner.info[$1.file]?.minutes ?? 99999, name($1)) }
        default: return list.sorted { (planner.average($0.id) ?? -1, name($1)) > (planner.average($1.id) ?? -1, name($0)) }
        }
    }
}

// MARK: - Recipe

struct RecipeDetailView: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.openURL) private var openURL
    let id: String
    @State private var note = ""
    @State private var noteLoaded = false
    @State private var confirmDay: String?
    @State private var confirmDelete = false

    var body: some View {
        let e = planner.entry(id)
        let r = planner.recipe(id)
        List {
            if let photo = e?.photo, let url = photo.url {
                Section {
                    AsyncImage(url: url) { phase in
                        if let img = phase.image { img.resizable().scaledToFill() }
                        else if phase.error != nil { Text("No picture available").foregroundStyle(.secondary) }
                        else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 260)
                    .clipped()
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if let credit = photo.credit {
                        if let link = photo.link, let u = URL(string: link) { Link(credit, destination: u) } else { Text(credit) }
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r?.name ?? id).font(.title2.bold())
                    if let e { Text(planner.meta(e, category: true)).foregroundStyle(.secondary) }
                    if let d = r?.shownDescription, !d.isEmpty { Text(d).padding(.top, 4) }
                }
            }
            Section("Your rating") {
                let stars = planner.mine(id)?.stars ?? 0
                StarPicker(stars: stars) { n in Task { await planner.rate(id, stars: n, comment: nil) } }
                if stars > 0, let t = RatingScale.text[stars] { Text("\(stars)★ \(t)").font(.subheadline).foregroundStyle(.secondary) }
                TextField("Add a note", text: $note, axis: .vertical)
                    .lineLimit(1...5)
                    .onSubmit(saveNote)
                if noteLoaded && note != (planner.mine(id)?.comment ?? "") {
                    Button("Save Note", action: saveNote)
                }
            }
            let mine = planner.myRatings(id).filter { $0.0 != planner.currentUser }
            let others = planner.otherRatings(id)
            if !mine.isEmpty || !others.isEmpty {
                Section("Ratings") {
                    ForEach(mine + others, id: \.0) { name, rating in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(name)
                                if !planner.members.contains(name), !planner.householdTitle(of: name).isEmpty {
                                    Text(planner.householdTitle(of: name)).font(.footnote).foregroundStyle(.indigo)
                                }
                                Spacer()
                                if let s = rating.stars {
                                    Text(String(repeating: "★", count: s) + String(repeating: "☆", count: 5 - s)).foregroundStyle(.orange)
                                }
                            }
                            if !rating.comment.isEmpty { Text(rating.comment).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            if let r, !r.ingredients.isEmpty {
                Section("Ingredients") { ForEach(Array(r.ingredients.enumerated()), id: \.offset) { Text($0.element) } }
            }
            if let r, !r.steps.isEmpty {
                Section("Steps") {
                    ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                            Text((s.name.map { $0 != s.text ? $0 + ". " : "" } ?? "") + s.text)
                        }
                    }
                }
            }
            Section {
                if let e, e.added {
                    if let u = e.url.flatMap(URL.init(string:)) { Link("Open the Original Recipe", destination: u) }
                    Text("Added by \(e.addedBy ?? "someone")" + (e.household == planner.household.id ? "" : " in \(e.household?.uppercased() ?? "another app")"))
                        .foregroundStyle(.secondary)
                    if e.household == planner.household.id {
                        Button("Delete This Recipe", role: .destructive) { confirmDelete = true }
                    }
                } else if let u = URL(string: e?.file ?? id, relativeTo: Config.site) {
                    Link("Open the Full Recipe Page", destination: u.absoluteURL)
                }
            }
        }
        .navigationTitle(r?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if planner.canSetMenu {
                        Menu("Plan for a Day") {
                            ForEach(planner.weekDays, id: \.self) { key in
                                Button(Day.label(key) + (planner.menu[key].map { $0 == id ? " (already set)" : " (replace \(planner.name($0)))" } ?? "")) {
                                    if let cur = planner.menu[key], cur != id { confirmDay = key } else { Task { await planner.setMenu(key, id) } }
                                }
                            }
                        }
                    }
                    Button(planner.queue[id] == nil ? "Add to Up Next" : "Remove from Up Next",
                           systemImage: planner.queue[id] == nil ? "text.badge.plus" : "text.badge.minus") {
                        Task { await planner.toggleUpNext(id) }
                    }
                } label: { Label("Plan", systemImage: "calendar.badge.plus") }
            }
        }
        .onAppear { if !noteLoaded { note = planner.mine(id)?.comment ?? ""; noteLoaded = true } }
        .onDisappear { if note != (planner.mine(id)?.comment ?? "") { saveNote() } }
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

    private func saveNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await planner.rate(id, stars: nil, comment: text) }
    }
}

// MARK: - Rating a dinner

struct RateTarget: Identifiable { let id: String; let dateKey: String }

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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(planner.name(target.id)).font(.title3.bold())
                        Text("\(Day.short(target.dateKey)) · rating as \(planner.currentUser ?? "")").foregroundStyle(.secondary)
                    }
                }
                Section {
                    StarPicker(stars: stars) { stars = $0 }.frame(maxWidth: .infinity)
                    Text(stars > 0 ? "\(stars)★ \(RatingScale.text[stars] ?? "")" : "Tap the stars to rate it.").foregroundStyle(.secondary)
                }
                Section("Note") {
                    TextField("What would you change next time?", text: $note, axis: .vertical).lineLimit(3...8)
                }
            }
            .navigationTitle(target.dateKey == Day.today ? "Rate Tonight's Dinner" : "Rate This Dinner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await planner.rate(target.id, stars: stars, comment: note.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
                    }
                    .disabled(stars == 0)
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
            .navigationTitle("Add a Recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(saving) }
            }
        }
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
                                       ingredients: ingredients, steps: steps, notes: notes) {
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
