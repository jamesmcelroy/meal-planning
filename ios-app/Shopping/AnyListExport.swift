import EventKit

/// Sends list items to the Reminders list that AnyList imports from, the same bridge as the Mac app.
@MainActor
enum AnyListExport {
    static let store = EKEventStore()
    static let listKey = "anyListRemindersList"

    static func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToReminders()) ?? false
    }
    static var lists: [EKCalendar] { store.calendars(for: .reminder).sorted { $0.title < $1.title } }
    static var chosenList: EKCalendar? {
        get { UserDefaults.standard.string(forKey: listKey).flatMap { store.calendar(withIdentifier: $0) } }
        set { UserDefaults.standard.set(newValue?.calendarIdentifier, forKey: listKey) }
    }

    /// Adds each title as a reminder; returns how many were added.
    static func send(_ titles: [String], to list: EKCalendar) throws -> Int {
        for t in titles {
            let r = EKReminder(eventStore: store)
            r.title = t
            r.calendar = list
            try store.save(r, commit: false)
        }
        try store.commit()
        return titles.count
    }
}
