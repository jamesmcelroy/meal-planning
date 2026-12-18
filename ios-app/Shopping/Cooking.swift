import SwiftUI
import UserNotifications

// The Cooking view (Figma screens 6 and 7, approved Dec 17, 2026): a full-screen cover with
// Ingredients | Steps, selection circles to check things off, a timer for every step that names
// a time, "Start Ahead" for water and ovens, countdowns to future steps, Info buttons that
// define cooking terms, and Done Cooking. Checks stay on this iPhone and clear at midnight.

// MARK: - Reading a recipe's steps

/// A time a step mentions: "3 to 4 minutes" -> 3...4 min.
struct StepTime: Hashable {
    var low: Int          // minutes
    var high: Int
    var text: String { low == high ? Self.words(high) : "\(low) to \(Self.words(high))" }
    var seconds: Int { high * 60 }
    static func words(_ m: Int) -> String { m >= 60 && m % 60 == 0 ? "\(m / 60) hr" : (m > 60 ? "\(m / 60) hr \(m % 60) min" : "\(m) min") }

    /// The first time named in a step, in minutes or hours.
    static func find(_ text: String) -> StepTime? {
        let t = text.lowercased()
        let unit = #"(minutes?|mins?|hours?|hrs?)\b"#
        if let m = t.firstMatch(of: try! Regex(#"(\d+)\s*(?:to|-|–|or)\s*(\d+)\s*"# + unit)),
           let a = Int(m.output[1].substring ?? ""), let b = Int(m.output[2].substring ?? "") {
            let k = (m.output[3].substring ?? "").hasPrefix("h") ? 60 : 1
            return StepTime(low: a * k, high: b * k)
        }
        if let m = t.firstMatch(of: try! Regex(#"(\d+)\s*"# + unit)), let a = Int(m.output[1].substring ?? "") {
            let k = (m.output[2].substring ?? "").hasPrefix("h") ? 60 : 1
            return StepTime(low: a * k, high: a * k)
        }
        return nil
    }
}

/// Something to start before a step needs it, like boiling water or preheating the oven.
struct StartAhead: Hashable, Identifiable {
    var id: String { title }
    var title: String          // "Boil water for the pasta"
    var minutes: Int           // rough time to get there
    var minutesText: String    // "About 12 min to boil"
    var neededAt: Int          // step index
    var startBefore = 0        // listed just above this step, so it's ready by neededAt
}

enum CookingTerms {
    /// Short definitions for the Info buttons. Matched as whole words in a step.
    static let all: [(term: String, definition: String)] = [
        ("baste", "Spoon pan juices or melted butter over food while it cooks."),
        ("blanch", "Boil briefly, then plunge into ice water to stop the cooking."),
        ("braise", "Brown, then cook slowly, covered, in a little liquid."),
        ("broil", "Cook under the oven's top heating element, close to the heat."),
        ("brown", "Cook over medium-high heat until the outside turns golden brown."),
        ("caramelize", "Cook slowly until the natural sugars turn golden and sweet."),
        ("deglaze", "Pour liquid into a hot pan and scrape up the browned bits."),
        ("dice", "Cut into small, even cubes, about 1/4 inch."),
        ("dredge", "Coat lightly in flour or crumbs, then shake off the extra."),
        ("emulsify", "Whisk two liquids that don't mix, like oil and vinegar, until smooth."),
        ("fold", "Gently mix with a spatula, lifting from the bottom, to keep air in."),
        ("julienne", "Cut into thin matchsticks."),
        ("marinate", "Soak in a seasoned liquid to add flavor."),
        ("mince", "Chop as finely as you can."),
        ("parboil", "Boil until partly cooked."),
        ("poach", "Cook gently in liquid that's just below a simmer."),
        ("pound", "Flatten with a meat mallet or heavy pan to an even thickness."),
        ("reduce", "Boil a liquid uncovered so some evaporates and it thickens."),
        ("render", "Cook fatty meat slowly so the fat melts out."),
        ("sauté", "Cook quickly in a little fat over medium-high heat, stirring."),
        ("saute", "Cook quickly in a little fat over medium-high heat, stirring."),
        ("score", "Make shallow cuts across the surface."),
        ("sear", "Brown the surface quickly over high heat."),
        ("simmer", "Cook just below a boil: small bubbles break the surface now and then."),
        ("temper", "Warm eggs slowly with a little hot liquid so they don't scramble."),
        ("whisk", "Beat quickly with a whisk to blend or add air."),
        ("zest", "Grate just the colored outer skin of a citrus fruit."),
    ]
    static func find(_ text: String) -> (term: String, definition: String)? {
        let t = text.lowercased()
        return all.first { t.firstMatch(of: try! Regex(#"\b"# + $0.term + #"(s|es|ed|d|ing)?\b"#)) != nil }
    }
}

struct CookingPlan {
    var ingredients: [String]
    var steps: [RecipeStep]
    var times: [StepTime?]
    var ahead: [StartAhead]

    init(_ r: RecipeInfo) {
        ingredients = r.ingredients
        steps = r.steps
        times = r.steps.map { StepTime.find($0.text) }
        var found: [StartAhead] = []
        for (i, s) in r.steps.enumerated() {
            let t = s.text.lowercased()
            if !found.contains(where: { $0.title.hasPrefix("Preheat") }),
               t.contains("oven") || t.contains("preheat") {
                if let m = t.firstMatch(of: #/(\d{3})\s*°?\s*(f\b|degrees)?/#), let deg = Int(m.1), deg >= 200, deg <= 550 {
                    found.append(StartAhead(title: "Preheat the oven to \(deg)°F", minutes: deg >= 425 ? 15 : 12,
                                            minutesText: "About \(deg >= 425 ? "15" : "12") min to heat", neededAt: i))
                }
            }
            if !found.contains(where: { $0.title.hasPrefix("Boil") }),
               t.contains("boil") || t.contains("according to package"), ["water", "pasta", "noodle", "spaghetti", "potato", "linguine", "penne"].contains(where: { t.contains($0) }) {
                let what = ["pasta", "noodle", "spaghetti", "linguine", "penne"].contains(where: { t.contains($0) }) ? "the pasta"
                         : t.contains("potato") ? "the potatoes" : nil
                found.append(StartAhead(title: "Boil water" + (what.map { " for " + $0 } ?? ""), minutes: 12,
                                        minutesText: "About 12 min to boil", neededAt: i))
            }
        }
        // Place each one where you'd start it: walk back from the step that needs it,
        // adding up step times (2 min when a step has none) until there's enough lead time.
        let times = self.times
        ahead = found.map { a in
            var a = a, j = a.neededAt, lead = 0
            while j > 0 && lead < a.minutes { j -= 1; lead += times[j]?.high ?? 2 }
            a.startBefore = j
            return a
        }
    }
}

// MARK: - What's checked and what's timing (this iPhone only)

@Observable @MainActor
final class CookingSession {
    let recipeID: String
    var ingredientChecks: Set<Int> = [] { didSet { save() } }
    var stepChecks: Set<Int> = [] { didSet { save() } }
    var startedAhead: [String: Date] = [:] { didSet { save() } }      // StartAhead title -> when it's ready
    var timers: [Int: Date] = [:] { didSet { save() } }               // step index -> when it ends

    private var key: String { "cooking." + recipeID }
    private struct Saved: Codable { var day: String; var ing: [Int]; var steps: [Int]; var ahead: [String: Date]; var timers: [Int: Date] }

    init(recipeID: String) {
        self.recipeID = recipeID
        // Checks clear at midnight: anything saved on an earlier day is dropped.
        if let d = UserDefaults.standard.data(forKey: "cooking." + recipeID),
           let s = try? JSONDecoder().decode(Saved.self, from: d), s.day == Day.today {
            ingredientChecks = Set(s.ing); stepChecks = Set(s.steps); startedAhead = s.ahead; timers = s.timers
        }
    }
    private func save() {
        let s = Saved(day: Day.today, ing: Array(ingredientChecks), steps: Array(stepChecks), ahead: startedAhead, timers: timers)
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key)
    }

    /// Done Cooking: clears every check and timer.
    func finish() {
        ingredientChecks = []; stepChecks = []; startedAhead = [:]; timers = [:]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: notificationIDs)
        UserDefaults.standard.removeObject(forKey: key)
    }
    private var notificationIDs: [String] { (0..<200).map { "\(key).step.\($0)" } + ["\(key).ahead"] }

    func startTimer(step: Int, seconds: Int, title: String) {
        let end = Date().addingTimeInterval(TimeInterval(seconds))
        timers[step] = end
        Self.notify(id: "\(key).step.\(step)", title: "Timer done", body: title, at: end)
    }
    func stopTimer(step: Int) {
        timers[step] = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["\(key).step.\(step)"])
    }
    func startAhead(_ a: StartAhead) {
        let end = Date().addingTimeInterval(TimeInterval(a.minutes * 60))
        startedAhead[a.title] = end
        Self.notify(id: "\(key).ahead", title: "Should be ready", body: a.title + ": should be ready about now.", at: end)
    }

    static func notify(id: String, title: String, body: String, at date: Date) {
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default; c.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
        }
    }
}

// MARK: - The view

struct CookingView: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var tab = "ingredients"
    @State private var session: CookingSession
    @State private var defining: Int?          // step index whose term is shown
    @State private var now = Date()            // ticks once a second for timers and countdowns

    init(id: String) {
        self.id = id
        _session = State(initialValue: CookingSession(recipeID: id))
    }

    var body: some View {
        let r = planner.recipe(id)
        let plan = r.map(CookingPlan.init)
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $tab) {
                        Text("Ingredients").tag("ingredients")
                        Text("Steps").tag("steps")
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if let plan {
                    if tab == "ingredients" { ingredients(plan) } else { steps(plan) }
                }
                Section {
                    Button {
                        session.finish()
                        dismiss()
                    } label: {
                        Text("Done Cooking").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityHint("Clears every check and timer and closes the cooking view.")
                }
            }
            .navigationTitle(r?.name ?? "Cooking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityHint("Closes the cooking view. Your checks stay until midnight.")
                }
            }
        }
        // Like Maps navigation: the screen stays on while you cook.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let before = session.timers.values.filter { $0 > now } + session.startedAhead.values.filter { $0 > now }
                now = Date()
                // VoiceOver hears it when a timer runs out while the app is open.
                if before.contains(where: { $0 <= now }) {
                    AccessibilityNotification.Announcement("Timer done").post()
                }
            }
        }
    }

    // MARK: Ingredients

    @ViewBuilder private func ingredients(_ plan: CookingPlan) -> some View {
        Section {
            ForEach(Array(plan.ingredients.enumerated()), id: \.offset) { i, text in
                CheckRow(checked: session.ingredientChecks.contains(i), title: text, subtitle: nil) {
                    session.ingredientChecks.formSymmetricDifference([i])
                }
            }
        } header: {
            Text("\(session.ingredientChecks.count) of \(plan.ingredients.count) taken out")
        } footer: {
            Text("Checks stay on this iPhone and clear at midnight.")
        }
    }

    // MARK: Steps

    @ViewBuilder private func steps(_ plan: CookingPlan) -> some View {
        let current = (0..<plan.steps.count).first { !session.stepChecks.contains($0) }
        // Start Ahead items sit in the steps, just before the step where you'd start them.
        let ahead = plan.ahead.filter { a in !session.stepChecks.contains(a.neededAt) }
        Section(current.map { "Step \($0 + 1) of \(plan.steps.count)" } ?? "All \(plan.steps.count) steps done") {
            ForEach(Array(plan.steps.enumerated()), id: \.offset) { i, step in
                ForEach(ahead.filter { $0.startBefore == i }) { a in aheadRow(a, now: now) }
                stepRow(i, step, plan: plan, current: current, now: now)
            }
        }
    }

    private func aheadRow(_ a: StartAhead, now: Date) -> some View {
        AdaptiveStack {
            Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(Color.timer)
                .frame(minWidth: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title)
                Text(aheadStatus(a, now: now)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if session.startedAhead[a.title] == nil {
                Button("Start") { session.startAhead(a) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Start: \(a.title)")
                    .accessibilityInputLabels(["Start", "Start \(a.title)"])
            } else {
                Image(systemName: "timer").foregroundStyle(Color.timer).accessibilityHidden(true)
            }
        }
    }

    private func aheadStatus(_ a: StartAhead, now: Date) -> String {
        let needed = "needed at step \(a.neededAt + 1)"
        guard let end = session.startedAhead[a.title] else { return "Start ahead · \(a.minutesText) · \(needed)" }
        let left = Int(end.timeIntervalSince(now))
        return left > 0 ? "Started · ready in about \(Int(ceil(Double(left) / 60))) min · \(needed)" : "Should be ready now · \(needed)"
    }

    @ViewBuilder private func stepRow(_ i: Int, _ step: RecipeStep, plan: CookingPlan, current: Int?, now: Date) -> some View {
        let checked = session.stepChecks.contains(i)
        let hasName = step.name != nil && step.name != step.text
        let term = CookingTerms.find(step.text)
        let time = plan.times[i]
        AdaptiveStack {
            CheckRow(checked: checked, title: hasName ? step.name! : step.text, subtitle: hasName ? step.text : nil,
                     status: status(i, plan: plan, current: current, now: now)) {
                session.stepChecks.formSymmetricDifference([i])
                if session.stepChecks.contains(i) { session.stopTimer(step: i) }
            }
            if let time, !checked {
                timerControl(i, time: time, title: hasName ? step.name! : "Step \(i + 1)", now: now)
            }
            if let term {
                Button { defining = i } label: { Image(systemName: "info.circle").font(.title3).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("What does \(term.term) mean?")
                    .accessibilityInputLabels(["Info", "Define \(term.term)"])
                    .popover(isPresented: Binding(get: { defining == i }, set: { if !$0 { defining = nil } })) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(term.term.capitalized).font(.headline)
                            Text(term.definition)
                        }
                        .padding()
                        .frame(idealWidth: 300)
                        .presentationCompactAdaptation(.popover)
                    }
            }
        }
    }

    /// "Step 3 · 3 to 4 min · timer 2:48", "Step 5 · 5 min timer · starts in about 10 min"
    private func status(_ i: Int, plan: CookingPlan, current: Int?, now: Date) -> String {
        var parts = ["Step \(i + 1)"]
        if session.stepChecks.contains(i) { parts.append("done"); return parts.joined(separator: " · ") }
        if let t = plan.times[i] {
            if let end = session.timers[i] {
                let left = Int(end.timeIntervalSince(now))
                parts.append(left > 0 ? "timer running" : "timer done")
            } else {
                parts.append(t.text + " timer")
            }
        }
        if let current, i > current {
            let mins = minutesUntil(i, plan: plan, current: current, now: now)
            parts.append(i == plan.steps.count - 1 ? "dinner in about \(mins) min" : "starts in about \(mins) min")
        }
        return parts.joined(separator: " · ")
    }

    /// Rough minutes until a later step starts: time left on the current step plus the steps between.
    /// Steps without a time count as 2 minutes.
    private func minutesUntil(_ target: Int, plan: CookingPlan, current: Int, now: Date) -> Int {
        var seconds = 0.0
        for j in current..<target where !session.stepChecks.contains(j) {
            if let end = session.timers[j] { seconds += max(0, end.timeIntervalSince(now)) }
            else { seconds += Double((plan.times[j]?.high ?? 2) * 60) }
        }
        return max(1, Int(ceil(seconds / 60)))
    }

    @ViewBuilder private func timerControl(_ i: Int, time: StepTime, title: String, now: Date) -> some View {
        if let end = session.timers[i] {
            let left = max(0, Int(end.timeIntervalSince(now)))
            Button { session.stopTimer(step: i) } label: {
                Label(String(format: "%d:%02d", left / 60, left % 60), systemImage: left > 0 ? "timer" : "bell.fill")
                    .monospacedDigit()
                    .foregroundStyle(Color.timer)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(left > 0 ? "Timer, \(left / 60) minutes \(left % 60) seconds left" : "Timer done")
            .accessibilityHint("Stops the timer.")
            .accessibilityInputLabels(["Stop timer", "Timer"])
        } else {
            Button("Start") { session.startTimer(step: i, seconds: time.seconds, title: title) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Start \(time.text) timer for step \(i + 1)")
                .accessibilityInputLabels(["Start", "Start timer"])
        }
    }
}

/// A list row with a selection circle on the left, like Mail and Files in Select mode.
/// Checked is shown by the filled circle AND the "done" wording, not by color alone.
struct CheckRow: View {
    let checked: Bool
    let title: String
    let subtitle: String?
    var status: String? = nil
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(checked ? .secondary : .primary).strikethrough(checked)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(checked ? "checked" : "not checked")
    }
}
