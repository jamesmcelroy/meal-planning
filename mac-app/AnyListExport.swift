import Cocoa
import EventKit

// Add Ingredients to AnyList: pick recipes, review one combined list, and the
// items go into a Reminders list that AnyList's "Reminders App Import" is
// linked to. AnyList offers to import them the next time it opens.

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

    /// Reminders lists, grouped by account the way Reminders shows them.
    func lists() -> [EKCalendar] {
        guard hasAccess else { return [] }
        return store.calendars(for: .reminder).filter { $0.allowsContentModifications }.sorted {
            let a = ($0.source?.title ?? "", $0.title.lowercased()), b = ($1.source?.title ?? "", $1.title.lowercased())
            return a < b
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

    func add(_ titles: [String], to list: EKCalendar) throws {
        for t in titles {
            let r = EKReminder(eventStore: store)
            r.title = t
            r.calendar = list
            try store.save(r, commit: false)
        }
        try store.commit()
        UserDefaults.standard.set(list.calendarIdentifier, forKey: Self.listIDKey)
        UserDefaults.standard.set(list.title, forKey: Self.listNameKey)
    }
}

final class AnyListSheetController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    struct Choice { let recipe: ShoppingRecipe; let detail: String; var on: Bool; let section: String }
    enum Row { case header(String), recipe(Int), item(ShoppingItem) }

    let outbox: RemindersOutbox
    var choices: [Choice] = []
    var items: [ShoppingItem] = []
    var rows: [Row] = []
    var reviewing = false
    var onFinish: ((Int, String) -> Void)?

    let titleLabel = NSTextField(labelWithString: "")
    let subtitle = NSTextField(wrappingLabelWithString: "")
    let table = NSTableView()
    let scroll = NSScrollView()
    let listLabel = NSTextField(labelWithString: "Reminders list:")
    let listPopup = NSPopUpButton()
    let accessNote = NSTextField(wrappingLabelWithString: "")
    let accessButton = NSButton(title: "Allow Access…", target: nil, action: nil)
    let backButton = NSButton(title: "Back", target: nil, action: nil)
    let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    let goButton = NSButton(title: "Next", target: nil, action: nil)
    var lists: [EKCalendar] = []

    init(outbox: RemindersOutbox, data: [String: Any]) {
        self.outbox = outbox
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.minSize = NSSize(width: 480, height: 420)
        super.init(window: w)
        func recipes(_ key: String) -> [(ShoppingRecipe, String)] {
            (data[key] as? [[String: Any]] ?? (data[key] as? [String: Any]).map { [$0] } ?? []).map {
                (ShoppingRecipe(file: $0["file"] as? String ?? "", name: $0["name"] as? String ?? "",
                                ingredients: $0["ingredients"] as? [String] ?? []), $0["detail"] as? String ?? "")
            }
        }
        let picked = recipes("picked")
        let weekList = recipes("week").filter { r in !picked.contains { $0.0.file == r.0.file } }
        let upNext = recipes("upNext").filter { r in !picked.contains { $0.0.file == r.0.file } }
        // A right-clicked recipe comes first and is the only one ticked;
        // otherwise the week's dinners are ticked.
        choices = picked.map { Choice(recipe: $0.0, detail: $0.1, on: true, section: "This Recipe") }
            + weekList.map { Choice(recipe: $0.0, detail: $0.1, on: picked.isEmpty, section: "This Week") }
            + upNext.map { Choice(recipe: $0.0, detail: $0.1, on: false, section: "Up Next") }
        buildUI()
        showRecipes()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout
    func buildUI() {
        guard let content = window?.contentView else { return }
        titleLabel.font = .boldSystemFont(ofSize: 15)
        subtitle.textColor = .secondaryLabelColor
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1)

        let col = NSTableColumn(identifier: .init("main"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.style = .inset
        table.usesAutomaticRowHeights = true
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.selectionHighlightStyle = .none
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        listPopup.target = self; listPopup.action = #selector(listChanged)
        accessNote.textColor = .secondaryLabelColor
        accessNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        accessButton.target = self; accessButton.action = #selector(accessClicked)

        backButton.target = self; backButton.action = #selector(backClicked)
        cancelButton.target = self; cancelButton.action = #selector(cancelClicked)
        cancelButton.keyEquivalent = "\u{1b}"
        goButton.target = self; goButton.action = #selector(goClicked)
        goButton.keyEquivalent = "\r"

        let listRow = NSStackView(views: [listLabel, listPopup, accessNote, accessButton])
        listRow.orientation = .horizontal; listRow.spacing = 8; listRow.alignment = .firstBaseline
        accessNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [backButton, spacer, cancelButton, goButton])
        buttons.orientation = .horizontal; buttons.spacing = 12

        let stack = NSStackView(views: [titleLabel, subtitle, scroll, listRow, buttons])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.setCustomSpacing(4, after: titleLabel)
        stack.setCustomSpacing(16, after: listRow)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            buttons.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor, constant: -20),
            listRow.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor, constant: -20),
        ])
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
    }

    // MARK: Step 1, recipes
    func showRecipes() {
        reviewing = false
        titleLabel.stringValue = "Add Ingredients to AnyList"
        subtitle.stringValue = choices.isEmpty
            ? "There are no dinners on this week's Meal Plan or in Up Next yet. Right-click any recipe to add its ingredients."
            : "Choose the recipes to shop for. The next step combines their ingredients into one list."
        rows = []
        var section = ""
        for (i, c) in choices.enumerated() {
            if c.section != section { section = c.section; rows.append(.header(section)) }
            rows.append(.recipe(i))
        }
        [listLabel, listPopup, accessNote, accessButton].forEach { $0.isHidden = true }
        backButton.isHidden = true
        table.reloadData()
        updateGoButton()
    }

    // MARK: Step 2, review
    func showReview() {
        reviewing = true
        let picked = choices.filter(\.on).map(\.recipe)
        items = ShoppingList.build(picked)
        titleLabel.stringValue = "Review Shopping List"
        subtitle.stringValue = "Untick anything you already have. Double-click an item to change its wording. Pantry staples are left off unless you tick them."
        let toBuy = items.filter { !$0.isStaple }, staples = items.filter(\.isStaple)
        rows = [.header("To Buy (\(picked.count) \(picked.count == 1 ? "recipe" : "recipes"))")] + toBuy.map { .item($0) }
        if !staples.isEmpty { rows += [.header("Pantry Staples")] + staples.map { .item($0) } }
        backButton.isHidden = false
        table.reloadData()
        table.scrollRowToVisible(0)
        refreshLists()
        if outbox.status == .notDetermined { outbox.requestAccess { [weak self] in self?.refreshLists() } }
    }

    func refreshLists() {
        guard reviewing else { return }
        lists = outbox.lists()
        listPopup.removeAllItems()
        let showPopup = outbox.hasAccess && !lists.isEmpty
        listLabel.isHidden = !showPopup; listPopup.isHidden = !showPopup
        accessNote.isHidden = showPopup
        accessButton.isHidden = true
        if showPopup {
            let accounts = Set(lists.map { $0.source?.title ?? "" })
            for c in lists {
                let title = accounts.count > 1 ? "\(c.title) (\(c.source?.title ?? ""))" : c.title
                listPopup.addItem(withTitle: title)
                listPopup.lastItem?.representedObject = c
                listPopup.lastItem?.image = Self.dot(c.color)
            }
            if let p = outbox.preferredList(in: lists), let i = lists.firstIndex(of: p) { listPopup.selectItem(at: i) }
        } else if outbox.status == .notDetermined {
            accessNote.stringValue = "Waiting for permission to use Reminders…"
        } else if outbox.wasRefused || !outbox.hasAccess {
            accessNote.stringValue = "This app isn't allowed to use Reminders. Turn it on in System Settings › Privacy & Security › Reminders."
            accessButton.title = "Open Privacy Settings"
            accessButton.isHidden = false
        } else {
            accessNote.stringValue = "There are no Reminders lists yet. In AnyList on your iPhone, turn on Settings › Reminders App Import and pick your grocery list."
        }
        updateGoButton()
    }

    static func dot(_ color: NSColor?) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in
            (color ?? .systemGray).setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true
        }
    }

    func updateGoButton() {
        if reviewing {
            let n = items.filter(\.include).count
            goButton.title = n == 1 ? "Add 1 Item" : "Add \(n) Items"
            goButton.isEnabled = n > 0 && outbox.hasAccess && listPopup.selectedItem != nil && !listPopup.isHidden
        } else {
            goButton.title = "Next"
            goButton.isEnabled = choices.contains { $0.on && !$0.recipe.ingredients.isEmpty }
        }
    }

    // MARK: Table
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }; return false
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let t):
            let cell = NSTableCellView()
            let l = NSTextField(labelWithString: t)
            l.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            l.textColor = .secondaryLabelColor
            l.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(l)
            NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                                         l.topAnchor.constraint(equalTo: cell.topAnchor, constant: 6),
                                         l.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2)])
            return cell
        case .recipe(let i):
            let c = choices[i]
            let empty = c.recipe.ingredients.isEmpty
            let detail = [c.detail, empty ? "No ingredients listed" : "\(c.recipe.ingredients.count) ingredients"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return checkRow(title: c.recipe.name, detail: detail, on: c.on && !empty, enabled: !empty, tag: i, editable: false)
        case .item(let item):
            return checkRow(title: item.title, detail: item.detail, on: item.include, enabled: true,
                            tag: items.firstIndex { $0 === item } ?? 0, editable: true)
        }
    }

    func checkRow(title: String, detail: String, on: Bool, enabled: Bool, tag: Int, editable: Bool) -> NSView {
        let cell = NSTableCellView()
        let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
        box.state = on ? .on : .off
        box.isEnabled = enabled
        box.tag = tag
        box.setAccessibilityLabel(title)
        let name = NSTextField(string: title)
        name.isEditable = editable; name.isSelectable = editable
        name.isBordered = false; name.drawsBackground = false
        name.lineBreakMode = .byTruncatingTail
        name.tag = tag
        name.delegate = self
        name.textColor = enabled ? .labelColor : .disabledControlTextColor
        name.cell?.usesSingleLineMode = true
        let sub = NSTextField(labelWithString: detail)
        sub.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        for v in [box, name, sub] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            box.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            name.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            sub.leadingAnchor.constraint(equalTo: name.leadingAnchor, constant: 2),
            sub.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            sub.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 0),
            sub.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
        ])
        return cell
    }

    @objc func toggled(_ box: NSButton) {
        let on = box.state == .on
        if reviewing { if items.indices.contains(box.tag) { items[box.tag].include = on } }
        else if choices.indices.contains(box.tag) { choices[box.tag].on = on }
        updateGoButton()
    }

    // An edited item keeps its new wording and is ticked.
    func controlTextDidEndEditing(_ note: Notification) {
        guard reviewing, let f = note.object as? NSTextField, items.indices.contains(f.tag) else { return }
        let text = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = items[f.tag]
        if text.isEmpty { f.stringValue = item.title; return }
        if text != item.title { item.customTitle = text; item.include = true; table.reloadData(); updateGoButton() }
    }

    // MARK: Buttons
    @objc func listChanged() { updateGoButton() }
    @objc func backClicked() { showRecipes() }
    @objc func cancelClicked() { close(code: .cancel) }
    @objc func accessClicked() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
    }
    @objc func goClicked() {
        window?.makeFirstResponder(nil)   // finish any edit in progress
        if !reviewing { showReview(); return }
        guard let list = listPopup.selectedItem?.representedObject as? EKCalendar else { return }
        let titles = items.filter(\.include).map(\.title)
        do {
            try outbox.add(titles, to: list)
            close(code: .OK)
            onFinish?(titles.count, list.title)
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't add the items to Reminders"
            a.informativeText = error.localizedDescription
            a.beginSheetModal(for: window!)
        }
    }
    func close(code: NSApplication.ModalResponse) {
        guard let w = window else { return }
        if let parent = w.sheetParent { parent.endSheet(w, returnCode: code) } else { w.close() }
    }
}
