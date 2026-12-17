import EventKit
import SwiftUI
import Observation

/// Events from this iPhone's own calendars, shown under each day of the Meal
/// Plan. You pick which calendars in Calendars (like the Mac app's Settings);
/// the choice stays on this phone.
@Observable @MainActor
final class CalendarService {
    private let store = EKEventStore()
    var allowed = false
    var asked = UserDefaults.standard.bool(forKey: "calendarsAsked")
    var calendars: [EKCalendar] = []
    var chosen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "calendarsChosen") ?? []) {
        didSet { UserDefaults.standard.set(Array(chosen), forKey: "calendarsChosen") }
    }
    private(set) var events: [String: [EKEvent]] = [:]     // date key -> events

    init() {
        allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if allowed { reload() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func requestAccess() async {
        asked = true
        UserDefaults.standard.set(true, forKey: "calendarsAsked")
        allowed = (try? await store.requestFullAccessToEvents()) ?? false
        reload()
    }

    func toggle(_ cal: EKCalendar) {
        if chosen.contains(cal.calendarIdentifier) { chosen.remove(cal.calendarIdentifier) } else { chosen.insert(cal.calendarIdentifier) }
        reload()
    }

    /// Loads two weeks either side of today for the chosen calendars.
    func reload() {
        guard allowed else { events = [:]; calendars = []; return }
        calendars = store.calendars(for: .event).sorted {
            ($0.source.title, $0.title) < ($1.source.title, $1.title)
        }
        let picked = calendars.filter { chosen.contains($0.calendarIdentifier) }
        guard !picked.isEmpty, let start = Day.date(Day.add(Day.today, -14)), let end = Day.date(Day.add(Day.today, 28)) else { events = [:]; return }
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: picked)
        var out: [String: [EKEvent]] = [:]
        for e in store.events(matching: pred) {
            // An event spanning several days shows on each of them.
            var key = Day.key(e.startDate)
            let last = Day.key(e.isAllDay ? e.endDate.addingTimeInterval(-1) : e.endDate)
            var guardCount = 0
            while key <= last && guardCount < 31 { out[key, default: []].append(e); key = Day.add(key, 1); guardCount += 1 }
        }
        for k in out.keys { out[k]?.sort { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) } }
        events = out
    }

    static func timeText(_ e: EKEvent) -> String {
        if e.isAllDay { return "All day" }
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        return f.string(from: e.startDate)
    }
}

struct CalendarsView: View {
    @Environment(CalendarService.self) private var cals
    var body: some View {
        List {
            if !cals.allowed {
                Section {
                    if cals.asked {
                        Link("Allow Calendars in Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                    } else {
                        Button("Show My Calendar Events") { Task { await cals.requestAccess() } }
                    }
                } footer: {
                    Text("Events from the calendars you pick show under each day of the Meal Plan, on this iPhone only.")
                }
            } else {
                let groups = Dictionary(grouping: cals.calendars, by: { $0.source.title })
                ForEach(groups.keys.sorted(), id: \.self) { account in
                    Section(account) {
                        ForEach(groups[account] ?? [], id: \.calendarIdentifier) { cal in
                            Button { cals.toggle(cal) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: cals.chosen.contains(cal.calendarIdentifier) ? "checkmark.square.fill" : "square")
                                        .font(.title3)
                                        .foregroundStyle(Color(cgColor: cal.cgColor))
                                    Text(cal.title).foregroundStyle(.primary)
                                }
                            }
                            .accessibilityAddTraits(cals.chosen.contains(cal.calendarIdentifier) ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .navigationTitle("Calendars")
    }
}
