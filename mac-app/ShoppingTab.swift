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

    static func load() -> ShoppingState {
        var s = ShoppingState()
        guard let d = UserDefaults.standard.dictionary(forKey: key) else { return s }
        s.picks = d["picks"] as? [String: Bool] ?? [:]
        s.added = d["added"] as? [String] ?? []
        s.removed = Set(d["removed"] as? [String] ?? [])
        s.staplesOn = Set(d["staplesOn"] as? [String] ?? [])
        s.titles = d["titles"] as? [String: String] ?? [:]
        s.sent = d["sent"] as? [String: String] ?? [:]
        return s
    }
    func save() {
        UserDefaults.standard.set(["picks": picks, "added": added, "removed": Array(removed).sorted(),
                                   "staplesOn": Array(staplesOn).sorted(), "titles": titles, "sent": sent], forKey: Self.key)
    }
}

final class ShoppingViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    struct Choice { let recipe: ShoppingRecipe; let detail: String; let section: String; let defaultOn: Bool }
    enum Side { case header(String), recipe(Int) }
    enum Section: Int { case toBuy, staples, removed }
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
    let countLabel = NSTextField(labelWithString: "")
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
        let bar = NSStackView(views: [listLabel, listPopup, accessNote, accessButton, spacer, sendButton])
        bar.orientation = .horizontal; bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 12, right: 20)
        let barLine = NSBox(); barLine.boxType = .separator

        let header = NSStackView(views: [titleLabel, countLabel])
        header.orientation = .vertical; header.alignment = .leading; header.spacing = 2
        header.edgeInsets = NSEdgeInsets(top: 14, left: 24, bottom: 6, right: 20)

        let main = NSView()
        for v in [header, itemScroll, emptyLabel, barLine, bar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; main.addSubview(v) }
        let side = NSView()
        for v in [sideEffect, sideScroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; side.addSubview(v) }
        let divider = NSBox(); divider.boxType = .separator
        for v in [side, divider, main] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }

        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 250),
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
        func recipes(_ key: String) -> [(ShoppingRecipe, String)] {
            (data[key] as? [[String: Any]] ?? []).map {
                (ShoppingRecipe(file: $0["file"] as? String ?? "", name: $0["name"] as? String ?? "",
                                ingredients: $0["ingredients"] as? [String] ?? []), $0["detail"] as? String ?? "")
            }
        }
        let week = recipes("week"), added = recipes("picked")
        let weekFiles = Set(week.map(\.0.file))
        let upNext = recipes("upNext").filter { !weekFiles.contains($0.0.file) }
        let extra = added.filter { r in !weekFiles.contains(r.0.file) && !upNext.contains { $0.0.file == r.0.file } }
        choices = week.map { Choice(recipe: $0.0, detail: $0.1, section: "This Week", defaultOn: state.sent[$0.0.file] == nil) }
            + extra.map { Choice(recipe: $0.0, detail: "", section: "Added", defaultOn: true) }
            + upNext.map { Choice(recipe: $0.0, detail: $0.1, section: "Up Next", defaultOn: false) }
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

    func isOn(_ c: Choice) -> Bool { !c.recipe.ingredients.isEmpty && (state.picks[c.recipe.file] ?? c.defaultOn) }

    func section(of item: ShoppingItem) -> Section {
        if state.removed.contains(item.key) { return .removed }
        if item.isStaple && !state.staplesOn.contains(item.key) { return .staples }
        return .toBuy
    }

    func rebuildItems() {
        let picked = choices.filter(isOn).map(\.recipe)
        items = ShoppingList.build(picked)
        for i in items { i.customTitle = state.titles[i.key] }
        let keys = Set(items.map(\.key))
        state.removed = state.removed.filter { keys.contains($0) }
        state.staplesOn = state.staplesOn.filter { keys.contains($0) }
        state.titles = state.titles.filter { keys.contains($0.key) }
        state.save()
        rows = []
        for s in [Section.toBuy, .staples, .removed] {
            let group = items.filter { section(of: $0) == s }
            if group.isEmpty && s != .toBuy { continue }
            rows.append(.header(s, group.count))
            rows += group.map { .item($0) }
        }
        if items.isEmpty { rows = [] }
        let toBuy = sendable.count
        countLabel.stringValue = picked.isEmpty ? "No dinners chosen"
            : "\(toBuy) \(toBuy == 1 ? "item" : "items") from \(picked.count) \(picked.count == 1 ? "dinner" : "dinners")"
        emptyLabel.isHidden = !items.isEmpty
        emptyLabel.stringValue = !loaded ? "Loading recipes…"
            : choices.isEmpty ? "Plan some dinners on the Meal Plan, or right-click any recipe and choose Add to Shopping List."
            : "Tick the dinners you're shopping for."
        itemTable.reloadData()
        updateSendButton()
    }

    var sendable: [ShoppingItem] { items.filter { section(of: $0) == .toBuy } }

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
            let title = s == .toBuy ? "To Buy" : s == .staples ? "Pantry Staples · not sent" : "Removed · not sent"
            return headerCell(s == .toBuy ? title : "\(title) (\(n))")
        case .item(let item):
            let s = section(of: item)
            let cell = NSTableCellView()
            let name = NSTextField(string: item.title)
            name.isEditable = s == .toBuy; name.isSelectable = s == .toBuy
            name.isBordered = false; name.drawsBackground = false
            name.lineBreakMode = .byTruncatingTail
            name.cell?.usesSingleLineMode = true
            name.delegate = self
            name.identifier = .init(item.key)
            name.textColor = s == .toBuy ? .labelColor : .secondaryLabelColor
            let sub = NSTextField(labelWithString: item.detail)
            sub.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            let icon = NSImageView(image: NSImage(systemSymbolName: s == .toBuy ? "cart" : s == .staples ? "takeoutbag.and.cup.and.straw" : "minus.circle",
                                                  accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            let v = twoLine(cell, lead: icon, name: name, sub: sub, room: s == .toBuy ? 8 : 100)
            if s != .toBuy {
                let put = NSButton(title: "Add to List", target: self, action: #selector(putBackClicked(_:)))
                put.bezelStyle = .inline
                put.controlSize = .small
                put.identifier = .init(item.key)
                put.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(put)
                NSLayoutConstraint.activate([put.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                                             put.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            }
            return v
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

    /// Delete key, and Edit › Delete.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { removeSelected(); return }
        super.keyDown(with: event)
    }
    @objc func delete(_ sender: Any?) { removeSelected() }

    func removeSelected() { setRemoved(selectedItems.filter { section(of: $0) == .toBuy }.map(\.key), true) }

    func setRemoved(_ keys: [String], _ on: Bool, staples: Bool = false) {
        guard !keys.isEmpty else { return }
        let before = state
        for k in keys {
            if on { state.removed.insert(k); state.staplesOn.remove(k) }
            else {
                state.removed.remove(k)
                if items.first(where: { $0.key == k })?.isStaple == true { state.staplesOn.insert(k) }
            }
        }
        state.save()
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(before) }
        view.window?.undoManager?.setActionName(on ? "Remove" : "Add to List")
        rebuildItems()
    }
    func restore(_ s: ShoppingState) {
        let now = state
        state = s; state.save(); rebuildItems()
        view.window?.undoManager?.registerUndo(withTarget: self) { vc in vc.restore(now) }
    }

    @objc func putBackClicked(_ b: NSButton) { if let k = b.identifier?.rawValue { setRemoved([k], false) } }

    @objc func itemDoubleClicked() {
        let r = itemTable.clickedRow
        guard rows.indices.contains(r), case .item(let it) = rows[r] else { return }
        if section(of: it) != .toBuy { setRemoved([it.key], false); return }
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
        let toBuy = targets.filter { section(of: $0) == .toBuy }, others = targets.filter { section(of: $0) != .toBuy }
        if !toBuy.isEmpty {
            let m = NSMenuItem(title: toBuy.count == 1 ? "Remove" : "Remove \(toBuy.count) Items", action: #selector(menuRemove(_:)), keyEquivalent: "")
            m.target = self; m.representedObject = toBuy.map(\.key)
            m.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
            menu.addItem(m)
            if toBuy.count == 1 {
                let e = NSMenuItem(title: "Change Wording", action: #selector(menuEdit(_:)), keyEquivalent: "")
                e.target = self; e.representedObject = r
                e.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
                menu.addItem(e)
                if toBuy[0].customTitle != nil {
                    let o = NSMenuItem(title: "Use Original Wording", action: #selector(menuOriginal(_:)), keyEquivalent: "")
                    o.target = self; o.representedObject = toBuy[0].key
                    menu.addItem(o)
                }
            }
        }
        if !others.isEmpty {
            let m = NSMenuItem(title: others.count == 1 ? "Add to List" : "Add \(others.count) Items to List", action: #selector(menuPutBack(_:)), keyEquivalent: "")
            m.target = self; m.representedObject = others.map(\.key)
            m.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
            menu.addItem(m)
        }
    }
    @objc func menuRemove(_ s: NSMenuItem) { setRemoved(s.representedObject as? [String] ?? [], true) }
    @objc func menuPutBack(_ s: NSMenuItem) { setRemoved(s.representedObject as? [String] ?? [], false) }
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
        for c in choices where isOn(c) { state.sent[c.recipe.file] = when; state.picks[c.recipe.file] = false }
        state.removed = []; state.staplesOn = []; state.titles = [:]
        state.save()
        view.window?.undoManager?.removeAllActions(withTarget: self)
        sideTable.reloadData()
        rebuildItems()
        onSent?(titles.count, list.title)
    }
}
