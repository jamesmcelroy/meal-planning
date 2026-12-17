import Cocoa
import EventKit

// The Shopping tab: pick the dinners you're shopping for, trim the combined
// list, and send it to AnyList. Items go into the Reminders list that
// AnyList's "Reminders App Import" is linked to; AnyList offers to import
// them the next time it opens, then clears them from Reminders.

final class RemindersOutbox {
    let store = EKEventStore()
    static let listIDKey = "anylistReminderListID"
    static let listNameKey = "anylistReminderListName"

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .reminder) }
    var hasAccess: Bool {
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status.rawValue == 3 // .authorized before macOS 14
    }
    var wasRefused: Bool { status == .denied || status == .restricted }

    func requestAccess(_ done: @escaping () -> Void) {
        let finish: (Bool, Error?) -> Void = { [weak self] _, _ in
            DispatchQueue.main.async { self?.store.reset(); done() }
        }
        if #available(macOS 14.0, *) { store.requestFullAccessToReminders(completion: finish) }
        else { store.requestAccess(to: .reminder, completion: finish) }
    }

    func lists() -> [EKCalendar] {
        guard hasAccess else { return [] }
        return store.calendars(for: .reminder).filter { $0.allowsContentModifications }.sorted {
            (($0.source?.title ?? ""), $0.title.lowercased()) < (($1.source?.title ?? ""), $1.title.lowercased())
        }
    }

    /// The list used last time, else one that looks like a grocery list.
    func preferredList(in lists: [EKCalendar]) -> EKCalendar? {
        let d = UserDefaults.standard
        if let id = d.string(forKey: Self.listIDKey), let c = lists.first(where: { $0.calendarIdentifier == id }) { return c }
        if let name = d.string(forKey: Self.listNameKey), let c = lists.first(where: { $0.title == name }) { return c }
        for word in ["grocer", "shopping", "anylist", "food"] {
            if let c = lists.first(where: { $0.title.lowercased().contains(word) }) { return c }
        }
        return lists.first
    }

    func remember(_ list: EKCalendar) {
        UserDefaults.standard.set(list.calendarIdentifier, forKey: Self.listIDKey)
        UserDefaults.standard.set(list.title, forKey: Self.listNameKey)
    }

    func add(_ titles: [String], to list: EKCalendar) throws {
        for t in titles {
            let r = EKReminder(eventStore: store)
            r.title = t
            r.calendar = list
            try store.save(r, commit: false)
        }
        try store.commit()
        remember(list)
    }
}

/// What the person changed on the Shopping tab, kept between launches until they send.
struct ShoppingState {
    static let key = "shoppingState"
    var picks: [String: Bool] = [:]          // recipe file -> ticked (overrides the default)
    var added: [String] = []                 // recipes added from a right-click menu
    var removed: Set<String> = []            // item keys taken off the list
    var staplesOn: Set<String> = []          // pantry staples put on the list
    var titles: [String: String] = [:]       // item key -> reworded title
    var sent: [String: String] = [:]         // recipe file -> when its ingredients were sent
    // Kept across lists: what the family usually has (learned when an item is unchecked),
    // and built-in staples they want on the list every time.
    var pantry: [String: String] = [:]       // item key -> how it was named
    var notPantry: Set<String> = []

    static func load() -> ShoppingState {
        var s = ShoppingState()
        guard let d = UserDefaults.standard.dictionary(forKey: key) else { return s }
        s.picks = d["picks"] as? [String: Bool] ?? [:]
        s.added = d["added"] as? [String] ?? []
        s.removed = Set(d["removed"] as? [String] ?? [])
        s.staplesOn = Set(d["staplesOn"] as? [String] ?? [])
        s.titles = d["titles"] as? [String: String] ?? [:]
        s.sent = d["sent"] as? [String: String] ?? [:]
        s.pantry = d["pantry"] as? [String: String] ?? [:]
        s.notPantry = Set(d["notPantry"] as? [String] ?? [])
        return s
    }
    func save() {
        UserDefaults.standard.set(["picks": picks, "added": added, "removed": Array(removed).sorted(),
                                   "staplesOn": Array(staplesOn).sorted(), "titles": titles, "sent": sent,
                                   "pantry": pantry, "notPantry": Array(notPantry).sorted()], forKey: Self.key)
    }
}

final class ShoppingViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    struct Choice { let recipe: ShoppingRecipe; let detail: String; let section: String; let defaultOn: Bool }
    enum Side { case header(String), recipe(Int) }
    enum Section: Int { case toBuy, staples }
    enum Row { case header(Section, Int), item(ShoppingItem) }

    let outbox = RemindersOutbox()
    var state = ShoppingState.load()
    var choices: [Choice] = []
    var sideRows: [Side] = []
    var items: [ShoppingItem] = []
    var rows: [Row] = []
    var lists: [EKCalendar] = []
    var loaded = false
    /// Asks the page for this week's dinners, Up Next and the added recipes.
    var fetch: ((_ files: [String], _ done: @escaping ([String: Any]?) -> Void) -> Void)?
    var onSent: ((Int, String) -> Void)?

    let sideTable = NSTableView()
    let itemTable = NSTableView()
    let titleLabel = NSTextField(labelWithString: "Shopping List")
    let countLabel = NSTextField(wrappingLabelWithString: "")
    let includeSentButton = NSButton(title: "Include Sent Dinners Again", target: nil, action: nil)
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let listLabel = NSTextField(labelWithString: "Send to:")
    let listPopup = NSPopUpButton()
    let accessNote = NSTextField(wrappingLabelWithString: "")
    let accessButton = NSButton(title: "Open Privacy Settings", target: nil, action: nil)
    let sendButton = NSButton(title: "Send to AnyList", target: nil, action: nil)

    // MARK: Layout
    override func loadView() {
        let root = NSView()

        // Left: the recipes you're shopping for
        let sideCol = NSTableColumn(identifier: .init("recipe")); sideCol.resizingMask = .autoresizingMask
        sideTable.addTableColumn(sideCol)
        sideTable.headerView = nil
        sideTable.style = .sourceList
        sideTable.usesAutomaticRowHeights = true
        sideTable.dataSource = self; sideTable.delegate = self
        sideTable.menu = NSMenu(); sideTable.menu?.delegate = self
        let sideScroll = NSScrollView(); sideScroll.documentView = sideTable; sideScroll.hasVerticalScroller = true
        sideScroll.drawsBackground = false
        let sideEffect = NSVisualEffectView(); sideEffect.material = .sidebar; sideEffect.blendingMode = .behindWindow

        // Right: the combined list
        let itemCol = NSTableColumn(identifier: .init("item")); itemCol.resizingMask = .autoresizingMask
        itemTable.addTableColumn(itemCol)
        itemTable.headerView = nil
        itemTable.style = .inset
        itemTable.usesAutomaticRowHeights = true
        itemTable.allowsMultipleSelection = true
        itemTable.dataSource = self; itemTable.delegate = self
        itemTable.menu = NSMenu(); itemTable.menu?.delegate = self
        itemTable.target = self; itemTable.doubleAction = #selector(itemDoubleClicked)
        let itemScroll = NSScrollView(); itemScroll.documentView = itemTable; itemScroll.hasVerticalScroller = true
        itemScroll.drawsBackground = false

        titleLabel.font = .boldSystemFont(ofSize: 20)
        countLabel.textColor = .secondaryLabelColor
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        listPopup.target = self; listPopup.action = #selector(listChanged)
        accessNote.textColor = .secondaryLabelColor
        accessNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        accessButton.target = self; accessButton.action = #selector(openPrivacy)
        sendButton.target = self; sendButton.action = #selector(sendClicked)
        sendButton.keyEquivalent = "\r"
        sendButton.image = NSImage(systemSymbolName: "cart.badge.plus", accessibilityDescription: nil)
        sendButton.imagePosition = .imageLeading

        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        accessNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let pantryButton = NSButton(title: "Manage Pantry…", target: self, action: #selector(managePantry))
        pantryButton.bezelStyle = .push
        let bar = NSStackView(views: [listLabel, listPopup, accessNote, accessButton, spacer, pantryButton, sendButton])
        bar.orientation = .horizontal; bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 12, right: 20)
        let barLine = NSBox(); barLine.boxType = .separator

        countLabel.lineBreakMode = .byWordWrapping
        countLabel.maximumNumberOfLines = 3
        countLabel.preferredMaxLayoutWidth = 700
        includeSentButton.target = self; includeSentButton.action = #selector(includeSent)
        includeSentButton.bezelStyle = .push
        includeSentButton.controlSize = .small
        let header = NSStackView(views: [titleLabel, countLabel, includeSentButton])
        header.setCustomSpacing(8, after: countLabel)
        header.orientation = .vertical; header.alignment = .leading; header.spacing = 2
        header.edgeInsets = NSEdgeInsets(top: 14, left: 24, bottom: 6, right: 20)

        let main = NSView()
        for v in [header, itemScroll, emptyLabel, barLine, bar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; main.addSubview(v) }
        let side = NSView()
        for v in [sideEffect, sideScroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; side.addSubview(v) }
        let divider = NSBox(); divider.boxType = .separator
        for v in [side, divider, main] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        // Every dinner on the Meal Plan is included, so there's no dinner picker.
        side.isHidden = true; divider.isHidden = true

        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 0),
            divider.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            main.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            main.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            main.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            main.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sideEffect.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            sideEffect.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            sideEffect.topAnchor.constraint(equalTo: side.topAnchor),
            sideEffect.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            sideScroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            sideScroll.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            sideScroll.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            sideScroll.bottomAnchor.constraint(equalTo: side.bottomAnchor),

            header.leadingAnchor.constraint(equalTo: main.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: main.trailingAnchor),
            header.topAnchor.constraint(equalTo: main.topAnchor),
            itemScroll.leadingAnchor.constraint(equalTo: main.leadingAnchor),
            itemScroll.trailingAnchor.constraint(equalTo: main.trailingAnchor),
            itemScroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            itemScroll.bottomAnchor.constraint(equalTo: barLine.topAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: itemScroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: itemScroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            barLine.leadingAnchor.constraint(equalTo: main.leadingAnchor),
            barLine.trailingAnchor.constraint(equalTo: main.trailingAnchor),
            barLine.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: main.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: main.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: main.bottomAnchor),
        ])
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Permission or lists may change in System Settings or Reminders while the app is open.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.view.isHidden else { return }
            self.refreshLists()
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: outbox.store, queue: .main) { [weak self] _ in
            self?.refreshLists()
        }
    }

    // MARK: Data
    /// Called when the tab appears, and after the plan changes.
    var lastData: NSDictionary?
    /// Saves a change to the family's shared pantry (op: learn, forget, always, unalways, import).
    var pantryChange: ((_ op: String, _ key: String, _ name: String) -> Void)?
    /// True once the shared pantry has loaded; until then (or outside the family) it stays on this Mac.
    var sharedPantry = false

    func applySharedPantry(_ p: [String: Any]) {
        let items = p["items"] as? [String: String] ?? [:]
        let always = Set(p["always"] as? [String] ?? [])
        var merged = items, mergedAlways = always
        // The first time, move what this Mac learned on its own into the shared pantry.
        let flag = "shoppingPantryMoved"
        if !UserDefaults.standard.bool(forKey: flag) {
            let localItems = state.pantry.filter { items[$0.key] == nil && !always.contains($0.key) }
            let localAlways = state.notPantry.subtracting(always).filter { items[$0] == nil }
            if !localItems.isEmpty || !localAlways.isEmpty,
               let json = try? JSONSerialization.data(withJSONObject: ["items": localItems, "always": Array(localAlways)]),
               let text = String(data: json, encoding: .utf8) {
                pantryChange?("import", "", text)
            }
            merged.merge(localItems) { a, _ in a }
            mergedAlways.formUnion(localAlways)
            UserDefaults.standard.set(true, forKey: flag)
        }
        sharedPantry = true
        state.pantry = merged
        state.notPantry = mergedAlways
        state.save()
    }

    /// Sends what changed in the pantry between two states to the shared pantry.
    func pushPantryDiff(from old: ShoppingState) {
        guard sharedPantry, let send = pantryChange else { return }
        for k in state.notPantry.subtracting(old.notPantry) { send("always", k, "") }
        for (k, name) in state.pantry where old.pantry[k] != name { send("learn", k, name) }
        for k in old.notPantry.subtracting(state.notPantry) where state.pantry[k] == nil { send("unalways", k, "") }
        for k in old.pantry.keys where state.pantry[k] == nil && !state.notPantry.contains(k) { send("forget", k, "") }
    }
    @objc func reloadQuietly() {
        fetch?(state.added) { [weak self] data in
            guard let self, let data, (data as NSDictionary) != self.lastData else { return }
            self.lastData = data as NSDictionary
            self.loaded = true
            self.setChoices(data)
        }
    }
    func reload() {
        lastData = nil
        reloadQuietly()
        refreshLists()
        if outbox.status == .notDetermined { outbox.requestAccess { [weak self] in self?.refreshLists() } }
    }

    func setChoices(_ data: [String: Any]) {
        if let p = data["pantry"] as? [String: Any] { applySharedPantry(p) }
        func recipes(_ key: String) -> [(ShoppingRecipe, String)] {
            (data[key] as? [[String: Any]] ?? []).map {
                (ShoppingRecipe(file: $0["file"] as? String ?? "", name: $0["name"] as? String ?? "",
                                ingredients: $0["ingredients"] as? [String] ?? []), $0["detail"] as? String ?? "")
            }
        }
        let week = recipes("week"), added = recipes("picked")
        let weekFiles = Set(week.map(\.0.file))
        let extra = added.filter { r in !weekFiles.contains(r.0.file) }
        choices = week.map { Choice(recipe: $0.0, detail: $0.1, section: "This Week", defaultOn: state.sent[$0.0.file] == nil) }
            + extra.map { Choice(recipe: $0.0, detail: "", section: "Added", defaultOn: true) }

        // Forget choices for recipes that have left the plan.
        let files = Set(choices.map(\.recipe.file))
        state.picks = state.picks.filter { files.contains($0.key) }
        state.sent = state.sent.filter { files.contains($0.key) }
        state.added = state.added.filter { files.contains($0) }
        state.save()
        sideRows = []
        var section = ""
        for (i, c) in choices.enumerated() {
            if c.section != section { section = c.section; sideRows.append(.header(section)) }
            sideRows.append(.recipe(i))
        }
        sideTable.reloadData()
        rebuildItems()
    }

    /// Every dinner on the Meal Plan (and any added from a right-click menu), except ones already sent.
    func isOn(_ c: Choice) -> Bool { !c.recipe.ingredients.isEmpty && state.sent[c.recipe.file] == nil }

    func section(of item: ShoppingItem) -> Section { item.isStaple ? .staples : .toBuy }

    /// Everything is ticked to buy except pantry staples; untick what you already have.
    func isIncluded(_ item: ShoppingItem) -> Bool {
        item.isStaple ? state.staplesOn.contains(item.key) : !state.removed.contains(item.key)
    }

    func rebuildItems() {
        let picked = choices.filter(isOn).map(\.recipe)
        items = ShoppingList.build(picked)
        for i in items {
            if state.pantry[i.key] != nil { i.isStaple = true }
            if state.notPantry.contains(i.key) { i.isStaple = false }
        }
        for i in items { i.customTitle = state.titles[i.key] }
        let keys = Set(items.map(\.key))
        state.removed = state.removed.filter { keys.contains($0) }
        state.staplesOn = state.staplesOn.filter { keys.contains($0) }
        state.titles = state.titles.filter { keys.contains($0.key) }
        state.save()
        rows = []
        for s in [Section.toBuy, .staples] {
            let group = items.filter { section(of: $0) == s }
            if group.isEmpty && s != .toBuy { continue }
            rows.append(.header(s, group.count))
            rows += group.map { .item($0) }
        }
        if items.isEmpty { rows = [] }
        let toBuy = sendable.count
        let names = choices.filter(isOn).map { c in c.detail.isEmpty ? c.recipe.name : "\(c.recipe.name) (\(c.detail))" }
        countLabel.stringValue = picked.isEmpty ? "" : "\(toBuy) \(toBuy == 1 ? "item" : "items") to buy for " + names.joined(separator: ", ")
        countLabel.isHidden = true   // the list speaks for itself
        let sentCount = choices.filter { state.sent[$0.recipe.file] != nil }.count
        includeSentButton.isHidden = sentCount == 0
        emptyLabel.isHidden = !items.isEmpty
        emptyLabel.stringValue = !loaded ? "Loading recipes…"
            : choices.isEmpty ? "Plan some dinners on the Meal Plan and their ingredients will show up here."
            : sentCount > 0 ? "Everything on the Meal Plan has been sent to AnyList. New dinners you plan will show up here."
            : "The dinners on the Meal Plan don't list any ingredients."
        itemTable.reloadData()
        updateSendButton()
    }

    var sendable: [ShoppingItem] { items.filter(isIncluded) }

    func refreshLists() {
        lists = outbox.lists()
        let selected = listPopup.selectedItem?.representedObject as? EKCalendar
        listPopup.removeAllItems()
        let showPopup = outbox.hasAccess && !lists.isEmpty
        listLabel.isHidden = !showPopup; listPopup.isHidden = !showPopup
        accessNote.isHidden = showPopup
        accessButton.isHidden = true
        if showPopup {
            let accounts = Set(lists.map { $0.source?.title ?? "" })
            for c in lists {
                listPopup.addItem(withTitle: accounts.count > 1 ? "\(c.title) (\(c.source?.title ?? ""))" : c.title)
                listPopup.lastItem?.representedObject = c
                listPopup.lastItem?.image = Self.dot(c.color)
            }
            let want = selected.flatMap { s in lists.first { $0.calendarIdentifier == s.calendarIdentifier } } ?? outbox.preferredList(in: lists)
            if let p = want, let i = lists.firstIndex(of: p) { listPopup.selectItem(at: i) }
        } else if outbox.status == .notDetermined {
            accessNote.stringValue = "Waiting for permission to use Reminders…"
        } else if !outbox.hasAccess {
            accessNote.stringValue = "This app isn't allowed to use Reminders, which is how items reach AnyList."
            accessButton.isHidden = false
        } else {
            accessNote.stringValue = "No Reminders lists yet. In AnyList, turn on Settings › Reminders App Import."
        }
        updateSendButton()
    }

    static func dot(_ color: NSColor?) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in
            (color ?? .systemGray).setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true
        }
    }

    func updateSendButton() {
        let n = sendable.count
        sendButton.title = n == 0 ? "Send to AnyList" : "Send \(n) to AnyList"
        sendButton.isEnabled = n > 0 && outbox.hasAccess && listPopup.selectedItem != nil && !listPopup.isHidden
    }

    /// From a recipe's right-click menu.
    func add(file: String) {
        if !state.added.contains(file) { state.added.append(file) }
        state.picks[file] = true
        state.sent[file] = nil
        state.save()
        reload()
    }

    // MARK: Tables
    func numberOfRows(in t: NSTableView) -> Int { t === sideTable ? sideRows.count : rows.count }

    func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool {
        if t === sideTable { if case .header = sideRows[row] { return true }; return false }
        if case .header = rows[row] { return true }; return false
    }

    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool {
        if t === sideTable { return false }
        if case .item = rows[row] { return true }; return false
    }

    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        if t === sideTable {
            switch sideRows[row] {
            case .header(let title): return headerCell(title)
            case .recipe(let i):
                let c = choices[i]
                let empty = c.recipe.ingredients.isEmpty
                var detail = c.detail
                if let when = state.sent[c.recipe.file] { detail = [detail, "Sent \(when)"].filter { !$0.isEmpty }.joined(separator: " · ") }
                if empty { detail = [detail, "No ingredients listed"].filter { !$0.isEmpty }.joined(separator: " · ") }
                let cell = NSTableCellView()
                let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(recipeToggled(_:)))
                box.state = isOn(c) ? .on : .off
                box.isEnabled = !empty
                box.tag = i
                box.setAccessibilityLabel(c.recipe.name)
                let name = NSTextField(labelWithString: c.recipe.name)
                name.lineBreakMode = .byTruncatingTail
                name.textColor = empty ? .disabledControlTextColor : .labelColor
                let sub = NSTextField(labelWithString: detail)
                sub.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                sub.textColor = .secondaryLabelColor
                sub.lineBreakMode = .byTruncatingTail
                return twoLine(cell, lead: box, name: name, sub: sub)
            }
        }
        switch rows[row] {
        case .header(let s, let n):
            if s == .toBuy {
                let ticked = items.filter { !$0.isStaple && isIncluded($0) }.count
                return headerCell("To Buy · \(ticked) of \(n) checked")
            }
            return headerCell("Pantry · usually on hand, unchecked unless you need them")
        case .item(let item):
            let on = isIncluded(item)
            let cell = NSTableCellView()
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(itemToggled(_:)))
            box.state = on ? .on : .off
            box.identifier = .init(item.key)
            box.setAccessibilityLabel(item.title)
            let name = NSTextField(string: item.title)
            name.isEditable = true; name.isSelectable = true
            name.isBordered = false; name.drawsBackground = false
            name.lineBreakMode = .byTruncatingTail
            name.cell?.usesSingleLineMode = true
            name.delegate = self
            name.identifier = .init(item.key)
            name.textColor = on ? .labelColor : .secondaryLabelColor
            let sub = NSTextField(labelWithString: item.detail)
            sub.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            return twoLine(cell, lead: box, name: name, sub: sub)
        }
    }

    func headerCell(_ title: String) -> NSView {
        let cell = NSTableCellView()
        let l = NSTextField(labelWithString: title)
        l.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(l)
        NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                                     l.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
                                     l.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3)])
        return cell
    }

    func twoLine(_ cell: NSTableCellView, lead: NSView, name: NSTextField, sub: NSTextField, room: CGFloat = 8) -> NSView {
        for v in [lead, name, sub] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            lead.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            lead.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            lead.widthAnchor.constraint(equalToConstant: 18),
            name.leadingAnchor.constraint(equalTo: lead.trailingAnchor, constant: 6),
            name.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -room),
            name.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5),
            sub.leadingAnchor.constraint(equalTo: name.leadingAnchor, constant: 2),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            sub.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            sub.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -5),
        ])
        return cell
    }

    // MARK: Actions
    @objc func recipeToggled(_ box: NSButton) {
        guard choices.indices.contains(box.tag) else { return }
        let file = choices[box.tag].recipe.file
        state.picks[file] = box.state == .on
        if box.state == .on { state.sent[file] = nil }
        state.save()
        sideTable.reloadData(forRowIndexes: IndexSet(integer: sideTable.row(for: box)), columnIndexes: [0])
        rebuildItems()
    }

    var selectedItems: [ShoppingItem] {
        itemTable.selectedRowIndexes.compactMap { i -> ShoppingItem? in
            guard rows.indices.contains(i), case .item(let it) = rows[i] else { return nil }
            return it
        }
    }

    /// Space checks or unchecks the selected items; Delete unchecks them.
    override func keyDown(with event: NSEvent) {
        let sel = selectedItems
        if event.keyCode == 49, !sel.isEmpty { setIncluded(sel.map(\.key), !sel.allSatisfy(isIncluded)); return }
        if event.keyCode == 51 || event.keyCode == 117 { setIncluded(sel.map(\.key), false); return }
        super.keyDown(with: event)
    }

    @objc func itemToggled(_ box: NSButton) {
        guard let k = box.identifier?.rawValue else { return }
        setIncluded([k], box.state == .on)
    }

    func setIncluded(_ keys: [String], _ on: Bool) {
        guard !keys.isEmpty else { return }
        let before = state
        for k in keys {
            guard let item = items.first(where: { $0.key == k }) else { continue }
            if item.isStaple {
                if on, state.pantry[k] != nil { state.pantry[k] = nil }      // learned by mistake: a normal item again
                else if on { state.staplesOn.insert(k) } else { state.staplesOn.remove(k) }
            } else if on {
                state.removed.remove(k)
            } else {
                // Unchecked: remember that we usually have it.
                state.pantry[k] = ShoppingList.capitalized(ShoppingList.pickName(item.names, plural: false, key: k))
                state.notPantry.remove(k)
                state.removed.remove(k)
            }
        }
        state.save()
        pushPantryDiff(from: before)
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(before) }
        view.window?.undoManager?.setActionName(on ? "Check" : "Uncheck")
        let selection = itemTable.selectedRowIndexes
        rebuildItems()
        itemTable.selectRowIndexes(selection, byExtendingSelection: false)
    }
    func restore(_ s: ShoppingState) {
        let now = state
        state = s; state.save()
        pushPantryDiff(from: now)
        rebuildItems()
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(now) }
    }

    @objc func itemDoubleClicked() {
        let r = itemTable.clickedRow
        guard rows.indices.contains(r), case .item(let it) = rows[r] else { return }
        if let cell = itemTable.view(atColumn: 0, row: r, makeIfNecessary: false),
           let field = cell.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }) {
            view.window?.makeFirstResponder(field)
        }
    }

    // A reworded item keeps its new wording until the list is sent.
    func controlTextDidEndEditing(_ note: Notification) {
        guard let f = note.object as? NSTextField, let key = f.identifier?.rawValue,
              let item = items.first(where: { $0.key == key }) else { return }
        let text = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == item.title { f.stringValue = item.title; return }
        state.titles[key] = text == item.autoTitle ? nil : text
        item.customTitle = state.titles[key]
        state.save()
    }

    // Right-click menus
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === sideTable.menu {
            let r = sideTable.clickedRow
            guard sideRows.indices.contains(r), case .recipe(let i) = sideRows[r] else { return }
            let c = choices[i]
            if c.section == "Added" {
                let m = NSMenuItem(title: "Remove from Shopping List", action: #selector(removeAdded(_:)), keyEquivalent: "")
                m.target = self; m.representedObject = c.recipe.file
                m.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
                menu.addItem(m)
            }
            return
        }
        let r = itemTable.clickedRow
        guard rows.indices.contains(r), case .item(let clicked) = rows[r] else { return }
        let targets = itemTable.selectedRowIndexes.contains(r) ? selectedItems : [clicked]
        let checked = targets.filter(isIncluded), unchecked = targets.filter { !isIncluded($0) }
        let regular = checked.filter { !$0.isStaple }
        if !regular.isEmpty {
            let m = NSMenuItem(title: "We Usually Have This", action: #selector(menuUncheck(_:)), keyEquivalent: "")
            m.target = self; m.representedObject = regular.map(\.key)
            m.image = NSImage(systemSymbolName: "cabinet", accessibilityDescription: nil)
            menu.addItem(m)
            let w = NSMenuItem(title: "Have It This Week Only", action: #selector(menuThisWeek(_:)), keyEquivalent: "")
            w.target = self; w.representedObject = regular.map(\.key)
            w.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
            menu.addItem(w)
        }
        let stapleOn = checked.filter(\.isStaple)
        if !stapleOn.isEmpty {
            let m = NSMenuItem(title: "Don't Need It", action: #selector(menuUncheck(_:)), keyEquivalent: "")
            m.target = self; m.representedObject = stapleOn.map(\.key)
            menu.addItem(m)
        }
        if !unchecked.isEmpty {
            let m = NSMenuItem(title: unchecked.count == 1 ? "Need to Buy" : "Need to Buy These \(unchecked.count)", action: #selector(menuCheck(_:)), keyEquivalent: "")
            m.target = self; m.representedObject = unchecked.map(\.key)
            m.image = NSImage(systemSymbolName: "cart.badge.plus", accessibilityDescription: nil)
            menu.addItem(m)
        }
        let staples = targets.filter(\.isStaple)
        if !staples.isEmpty {
            let a = NSMenuItem(title: "Always Put on the List", action: #selector(menuAlwaysBuy(_:)), keyEquivalent: "")
            a.target = self; a.representedObject = staples.map(\.key)
            a.image = NSImage(systemSymbolName: "cart", accessibilityDescription: nil)
            menu.addItem(a)
        }
        if targets.count == 1 {
            menu.addItem(.separator())
            let e = NSMenuItem(title: "Change Wording", action: #selector(menuEdit(_:)), keyEquivalent: "")
            e.target = self; e.representedObject = r
            e.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
            menu.addItem(e)
            if targets[0].customTitle != nil {
                let o = NSMenuItem(title: "Use Original Wording", action: #selector(menuOriginal(_:)), keyEquivalent: "")
                o.target = self; o.representedObject = targets[0].key
                menu.addItem(o)
            }
        }
    }
    @objc func menuThisWeek(_ s: NSMenuItem) {
        let keys = s.representedObject as? [String] ?? []
        let before = state
        for k in keys { state.removed.insert(k) }
        state.save()
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(before) }
        view.window?.undoManager?.setActionName("Uncheck")
        rebuildItems()
    }
    @objc func menuAlwaysBuy(_ s: NSMenuItem) {
        let keys = s.representedObject as? [String] ?? []
        let before = state
        for k in keys { state.pantry[k] = nil; state.notPantry.insert(k); state.staplesOn.remove(k); state.removed.remove(k) }
        state.save()
        pushPantryDiff(from: before)
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(before) }
        view.window?.undoManager?.setActionName("Always Put on the List")
        rebuildItems()
    }

    // MARK: Manage Pantry

    @objc func managePantry() {
        let sheet = PantrySheetController(state: state) { [weak self] pantry, notPantry in
            guard let self else { return }
            let before = self.state
            self.state.pantry = pantry; self.state.notPantry = notPantry; self.state.save()
            self.pushPantryDiff(from: before)
            self.view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(before) }
            self.view.window?.undoManager?.setActionName("Change Pantry")
            self.rebuildItems()
        }
        presentAsSheet(sheet)
    }

    @objc func menuUncheck(_ s: NSMenuItem) { setIncluded(s.representedObject as? [String] ?? [], false) }
    @objc func menuCheck(_ s: NSMenuItem) { setIncluded(s.representedObject as? [String] ?? [], true) }
    @objc func menuEdit(_ s: NSMenuItem) {
        guard let r = s.representedObject as? Int,
              let cell = itemTable.view(atColumn: 0, row: r, makeIfNecessary: false),
              let field = cell.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }) else { return }
        view.window?.makeFirstResponder(field)
    }
    @objc func menuOriginal(_ s: NSMenuItem) {
        guard let k = s.representedObject as? String else { return }
        state.titles[k] = nil; state.save(); rebuildItems()
    }
    @objc func removeAdded(_ s: NSMenuItem) {
        guard let f = s.representedObject as? String else { return }
        state.added.removeAll { $0 == f }; state.picks[f] = nil; state.save(); reload()
    }

    @objc func includeSent() {
        state.sent = [:]; state.save(); rebuildItems()
    }

    @objc func listChanged() {
        if let c = listPopup.selectedItem?.representedObject as? EKCalendar { outbox.remember(c) }
        updateSendButton()
    }
    @objc func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
    }

    @objc func sendClicked() {
        view.window?.makeFirstResponder(nil)   // finish any wording change first
        guard let list = listPopup.selectedItem?.representedObject as? EKCalendar else { return }
        let titles = sendable.map(\.title)
        guard !titles.isEmpty else { return }
        do {
            try outbox.add(titles, to: list)
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't add the items to Reminders"
            a.informativeText = error.localizedDescription
            if let w = view.window { a.beginSheetModal(for: w) }
            return
        }
        // Start fresh: the dinners just sent stay listed but unticked.
        let f = DateFormatter(); f.dateFormat = "EEE h:mm a"
        let when = f.string(from: Date()).replacingOccurrences(of: ":00 ", with: " ")
        for c in choices where isOn(c) { state.sent[c.recipe.file] = when }
        state.removed = []; state.staplesOn = []; state.titles = [:]
        state.save()
        view.window?.undoManager?.removeAllActions(withTarget: self)
        sideTable.reloadData()
        rebuildItems()
        onSent?(titles.count, list.title)
    }
}


/// Lists what the app has learned the family usually has on hand, and the staples
/// they want on the list every time, so either can be undone.
final class PantrySheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    enum Row { case header(String), learned(String, String), always(String) }
    var pantry: [String: String]
    var notPantry: Set<String>
    let onDone: ([String: String], Set<String>) -> Void
    let table = NSTableView()
    var rows: [Row] = []
    let removeButton = NSButton(title: "Remove", target: nil, action: nil)

    init(state: ShoppingState, onDone: @escaping ([String: String], Set<String>) -> Void) {
        pantry = state.pantry; notPantry = state.notPantry; self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 420))
        let title = NSTextField(labelWithString: "Pantry")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize + 2)
        let note = NSTextField(wrappingLabelWithString: "Items you unchecked are remembered as things you usually have, and start unchecked next time. Remove one to put it back on the list by default.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        table.style = .inset
        table.headerView = nil
        table.allowsMultipleSelection = true
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.dataSource = self; table.delegate = self
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        removeButton.target = self; removeButton.action = #selector(removeSelected)
        removeButton.isEnabled = false
        let done = NSButton(title: "Done", target: self, action: #selector(finish))
        done.keyEquivalent = "\r"
        let spacer = NSView()
        let buttons = NSStackView(views: [removeButton, spacer, done])
        for v in [title, note, scroll, buttons] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            note.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            note.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            note.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])
        view = root
        reload()
    }

    func reload() {
        rows = []
        let learned = pantry.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        rows.append(.header("Usually Have"))
        rows += learned.isEmpty ? [.header("Nothing yet. Uncheck an item to add it.")] : learned.map { .learned($0.key, $0.value) }
        if !notPantry.isEmpty {
            rows.append(.header("Always on the List"))
            rows += notPantry.sorted().map { .always($0) }
        }
        table.reloadData()
        removeButton.isEnabled = false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { if case .header = rows[row] { return true }; return false }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { if case .header = rows[row] { return false }; return true }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let text: String
        switch rows[row] {
        case .header(let t): text = t
        case .learned(_, let name): text = name
        case .always(let key): text = ShoppingList.capitalized(key)
        }
        let cell = NSTableCellView()
        let f = NSTextField(labelWithString: text)
        if case .header = rows[row] { f.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize); f.textColor = .secondaryLabelColor }
        f.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(f)
        NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                                     f.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                                     f.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) { removeButton.isEnabled = !table.selectedRowIndexes.isEmpty }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { removeSelected(); return }
        super.keyDown(with: event)
    }
    @objc func removeSelected() {
        for r in table.selectedRowIndexes {
            switch rows[r] {
            case .learned(let k, _): pantry[k] = nil
            case .always(let k): notPantry.remove(k)
            case .header: break
            }
        }
        reload()
    }
    @objc func finish() { onDone(pantry, notPantry); dismiss(nil) }
}
