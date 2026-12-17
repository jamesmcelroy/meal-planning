import Cocoa
import WebKit

let appName = "McElroy Family Dinners"
let defaultHome = URL(string: "https://jamesmcelroy.github.io/meal-planning/")!

// The page's tabs, in order.
let views: [(id: String, title: String, symbol: String)] = [
    ("tonight", "Meal Plan", "fork.knife"),
    ("vote", "Vote", "hand.raised"),
    ("recipes", "Recipes", "book"),
]

// How the Recipes tab shows recipes.
let recipeModes: [(id: String, title: String, symbol: String)] = [
    ("list", "List", "list.bullet"), ("grid", "Grid", "square.grid.2x2"), ("table", "Table", "tablecells"),
]

let sortOptions: [(id: String, title: String)] = [
    ("rating", "Highest Rated"), ("name", "Name"), ("quickest", "Quickest to Cook"),
]

extension NSToolbarItem.Identifier {
    static let views = NSToolbarItem.Identifier("views")
    static let search = NSToolbarItem.Identifier("search")
    static let person = NSToolbarItem.Identifier("person")
    static let sort = NSToolbarItem.Identifier("sort")
    static let recipeMode = NSToolbarItem.Identifier("recipeMode")
}

// MARK: - Sidebar (a native source list; the page says what goes in it)
final class SidebarNode {
    let id: String, title: String, symbol: String?, count: Int?, isGroup: Bool
    var children: [SidebarNode] = []
    init(id: String, title: String, symbol: String?, count: Int?, isGroup: Bool) {
        self.id = id; self.title = title; self.symbol = symbol; self.count = count; self.isGroup = isGroup
    }
}

final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    var sections: [SidebarNode] = []
    var onSelect: ((String) -> Void)?
    private var suppress = false
    private var signature = ""

    override func loadView() {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.style = .sourceList
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.backgroundColor = .clear
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel("Sidebar")
        scroll.documentView = outline
        view = scroll
    }

    func update(_ raw: [[String: Any]], selected: String?) {
        let data = (try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])) ?? Data()
        let sig = (String(data: data, encoding: .utf8) ?? "") + "|" + (selected ?? "")
        if sig == signature { return }
        signature = sig
        sections = raw.map { s in
            let title = s["title"] as? String ?? ""
            let g = SidebarNode(id: "group:" + title, title: title, symbol: nil, count: nil, isGroup: true)
            g.children = (s["items"] as? [[String: Any]] ?? []).map {
                SidebarNode(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "",
                            symbol: $0["symbol"] as? String, count: $0["count"] as? Int, isGroup: false)
            }
            return g
        }
        suppress = true
        let top = outline.enclosingScrollView?.contentView.bounds.origin ?? .zero
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        outline.deselectAll(nil)
        for row in 0..<outline.numberOfRows where (outline.item(atRow: row) as? SidebarNode)?.id == selected {
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        outline.enclosingScrollView?.contentView.scroll(to: top)
        suppress = false
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? SidebarNode)?.children.count ?? sections.count
    }
    func outlineView(_ o: NSOutlineView, child i: Int, ofItem item: Any?) -> Any {
        (item as? SidebarNode)?.children[i] ?? sections[i]
    }
    func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? SidebarNode)?.isGroup ?? false }
    func outlineView(_ o: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? SidebarNode)?.isGroup ?? false }
    func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool { !((item as? SidebarNode)?.isGroup ?? true) }

    func outlineView(_ o: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? SidebarNode else { return nil }
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: n.title)
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.textField = text
        cell.addSubview(text)
        if n.isGroup {
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            return cell
        }
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: n.symbol ?? "tag", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        image.translatesAutoresizingMaskIntoConstraints = false
        cell.imageView = image
        cell.addSubview(image)
        let count = NSTextField(labelWithString: n.count.map(String.init) ?? "")
        count.textColor = .secondaryLabelColor
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        count.alignment = .right
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(count)
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 18),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 6),
            count.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            count.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        cell.setAccessibilityLabel(n.count.map { "\(n.title), \($0)" } ?? n.title)
        return cell
    }

    func outlineViewSelectionDidChange(_ note: Notification) {
        if suppress { return }
        if let node = outline.item(atRow: outline.selectedRow) as? SidebarNode, !node.isGroup { onSelect?(node.id) }
    }
}

// The window's split view; the sidebar toggle is off when the current tab has no sidebar.
final class MainSplitController: NSSplitViewController {
    var sidebarAvailable = false
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(toggleSidebar(_:)) && !sidebarAvailable { return false }
        return super.validateUserInterfaceItem(item)
    }
}

// Holds the web view below the toolbar.
final class WebHostController: NSViewController {
    let webView: WKWebView
    init(webView: WKWebView) { self.webView = webView; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() {
        let v = NSView()
        webView.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: v.bottomAnchor)])
        view = v
    }
}

// A recipe in its own window: the same site, showing just that recipe (#recipe=<file>).
final class RecipeWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    let file: String
    let home: URL
    let webView: WKWebView
    var onClose: (() -> Void)?

    init(file: String, name: String, home: URL) {
        self.file = file
        self.home = home
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(WKUserScript(
            source: "document.documentElement.classList.add('in-mac-app'); window.FD_NATIVE = true;",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsMagnification = true
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 820),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = name.isEmpty ? appName : name
        win.contentView = webView
        win.minSize = NSSize(width: 420, height: 360)
        win.tabbingMode = .automatic
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        var comps = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        comps.percentEncodedFragment = "recipe=" + (file.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? file)
        webView.load(URLRequest(url: comps.url!))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ n: Notification) { onClose?() }

    func webView(_ webView: WKWebView, didFinish nav: WKNavigation!) {
        if let t = webView.title, !t.isEmpty, webView.url?.fragment?.hasPrefix("recipe=") == true { window?.title = t }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        if ["about", "blob", "data"].contains(url.scheme ?? "") || url.host == home.host || action.targetFrame?.isMainFrame == false {
            return decisionHandler(.allow)
        }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith c: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { NSWorkspace.shared.open(url) }
        return nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK")
        a.beginSheetModal(for: window!) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window!) { r in completionHandler(r == .alertFirstButtonReturn) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate,
                         WKScriptMessageHandler, NSToolbarDelegate, NSSearchFieldDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    var homeURL = defaultHome
    let segmented = NSSegmentedControl()
    var searchItem: NSSearchToolbarItem!
    let personButton = NSButton()
    var currentView = "tonight"
    var currentUser: String?
    var pendingView: String?
    var pendingSearch: String?
    let split = MainSplitController()
    let sidebar = SidebarController()
    var sidebarItem: NSSplitViewItem!
    var sidebarWanted = true      // the person's own show/hide choice for tabs that have a sidebar
    var sidebarStateSet = false
    var sortItem: NSMenuToolbarItem?
    var currentSort = "rating"
    let modeControl = NSSegmentedControl()
    var modeItem: NSToolbarItem?
    var currentRecipeMode = "list"
    var recipeWindows: [String: RecipeWindowController] = [:]

    func applicationDidFinishLaunching(_ note: Notification) {
        // For testing a local copy: launch with  -homeURL http://localhost:PORT/
        if let s = UserDefaults.standard.string(forKey: "homeURL"), let u = URL(string: s) { homeURL = u }
        applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "system")
        buildMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.checkForUpdates(userAsked: false) }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // keeps the family password and settings between launches
        let ucc = config.userContentController
        // Tells the page it's inside the Mac app, before any of its own scripts run.
        ucc.addUserScript(WKUserScript(source: "document.documentElement.classList.add('in-mac-app'); window.FD_NATIVE = true;",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #if DEBUG_LOCAL
        ucc.addUserScript(WKUserScript(source: "if (location.hostname === 'localhost') { localStorage.setItem('mealAppUnlocked','yes'); if (!localStorage.getItem('familyDinners.user')) localStorage.setItem('familyDinners.user','James'); }",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #endif
        ucc.add(self, name: "familyDinners")

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true

        sidebar.onSelect = { [weak self] id in
            self?.callPage("window.FamilyDinnersApp && FamilyDinnersApp.setScope(\(self?.jsString(id) ?? "''"))")
        }
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 300
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = true
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: WebHostController(webView: webView)))
        split.splitView.autosaveName = "FamilyDinnersSplit"

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = appName
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1280, height: 860))
        window.minSize = NSSize(width: 960, height: 600)
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [.views]
        window.toolbar = toolbar
        window.center()
        window.setFrameAutosaveName("FamilyDinnersMain")
        window.makeKeyAndOrderFront(nil)
        updateControls()
        webView.load(URLRequest(url: homeURL))
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    // MARK: Toolbar
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .views, .flexibleSpace, .recipeMode, .sort, .search, .person]
    }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(t)
    }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        switch id {
        case .views:
            segmented.segmentCount = views.count
            segmented.segmentStyle = .automatic
            segmented.trackingMode = .selectOne
            for (i, v) in views.enumerated() {
                segmented.setLabel(v.title, forSegment: i)
                segmented.setWidth(96, forSegment: i)
            }
            segmented.target = self
            segmented.action = #selector(segmentChanged)
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "View"
            item.view = segmented
            return item
        case .recipeMode:
            modeControl.segmentCount = recipeModes.count
            modeControl.trackingMode = .selectOne
            modeControl.segmentStyle = .automatic
            for (i, m) in recipeModes.enumerated() {
                modeControl.setImage(NSImage(systemSymbolName: m.symbol, accessibilityDescription: m.title), forSegment: i)
                modeControl.setToolTip("View as \(m.title)", forSegment: i)
                modeControl.setWidth(32, forSegment: i)
            }
            modeControl.target = self
            modeControl.action = #selector(recipeModeChanged)
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "View As"
            item.view = modeControl
            item.isHidden = true
            modeItem = item
            return item
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = "Search recipes"
            item.searchField.delegate = self
            item.searchField.sendsSearchStringImmediately = true
            item.searchField.target = self
            item.searchField.action = #selector(searchChanged(_:))
            item.preferredWidthForSearchField = 240
            item.label = "Search"
            searchItem = item
            return item
        case .sort:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "Sort")
            item.label = "Sort"
            item.toolTip = "Sort recipes"
            let menu = NSMenu(title: "Sort By")
            for o in sortOptions {
                let mi = NSMenuItem(title: o.title, action: #selector(setSort(_:)), keyEquivalent: "")
                mi.target = self; mi.representedObject = o.id; menu.addItem(mi)
            }
            item.menu = menu
            item.showsIndicator = true
            item.isHidden = true
            sortItem = item
            return item
        case .person:
            personButton.bezelStyle = .toolbar
            personButton.image = NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: "Person")
            personButton.imagePosition = .imageLeading
            personButton.target = self
            personButton.action = #selector(switchPerson)
            personButton.toolTip = "Switch to another family member"
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Person"
            item.view = personButton
            return item
        default: return nil
        }
    }

    func updateControls() {
        let signedIn = currentUser != nil
        segmented.isEnabled = signedIn
        if let i = views.firstIndex(where: { $0.id == currentView }), signedIn { segmented.selectedSegment = i }
        else { segmented.selectedSegment = -1 }
        searchItem?.searchField.isEnabled = signedIn
        personButton.title = currentUser ?? "Choose person"
        personButton.isEnabled = signedIn
        sortItem?.isHidden = !(signedIn && currentView == "recipes" && onFamilyPage)
        modeItem?.isHidden = !(signedIn && currentView == "recipes" && onFamilyPage)
        modeControl.selectedSegment = recipeModes.firstIndex(where: { $0.id == currentRecipeMode }) ?? 0
        window?.subtitle = ""
    }

    // Shows the sidebar on tabs that have one (unless the person hid it) and hides it elsewhere.
    func setSidebar(available: Bool) {
        if available == split.sidebarAvailable && sidebarItem.isCollapsed == (!available || !sidebarWanted) { return }
        if !available && split.sidebarAvailable { sidebarWanted = !sidebarItem.isCollapsed }
        split.sidebarAvailable = available
        let collapse = !available || !sidebarWanted
        if sidebarItem.isCollapsed != collapse { sidebarItem.animator().isCollapsed = collapse }
    }

    // MARK: Page bridge
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["type"] as? String == "menu" { showContextMenu(body); return }
        if body["type"] as? String == "openRecipe" { openRecipeWindow(body); return }
        if let m = body["recipeMode"] as? String { currentRecipeMode = m }
        currentView = body["view"] as? String ?? currentView
        currentUser = body["user"] as? String
        if let s = body["search"] as? String, let field = searchItem?.searchField,
           field.currentEditor() == nil, field.stringValue != s { field.stringValue = s }
        if let s = body["sort"] as? String { currentSort = s }
        let sections = body["sidebar"] as? [[String: Any]] ?? []
        if !sections.isEmpty { sidebar.update(sections, selected: body["scope"] as? String) }
        // Leave a sidebar the person just hid alone; only follow the tab when it changes.
        let available = !sections.isEmpty && currentUser != nil
        if available != split.sidebarAvailable || !sidebarStateSet { sidebarStateSet = true; setSidebar(available: available) }
        updateControls()
    }

    var onFamilyPage: Bool {
        guard let u = webView.url, u.host == homeURL.host else { return false }
        let base = homeURL.path.hasSuffix("/") ? homeURL.path : homeURL.path + "/"
        return u.path == homeURL.path || u.path == base || u.path == base + "index.html"
    }

    func callPage(_ js: String) { webView.evaluateJavaScript(js, completionHandler: nil) }

    func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        return String(data: data, encoding: .utf8)!.dropFirst().dropLast().description
    }

    func show(view id: String) {
        if onFamilyPage { callPage("window.FamilyDinnersApp && FamilyDinnersApp.setView(\(jsString(id)))") }
        else { pendingView = id; webView.load(URLRequest(url: homeURL)) }
    }

    @objc func segmentChanged() {
        let i = segmented.selectedSegment
        guard i >= 0 && i < views.count else { return }
        show(view: views[i].id)
    }
    @objc func showMealPlan() { show(view: "tonight") }
    @objc func showVote() { show(view: "vote") }
    @objc func showRecipes() { show(view: "recipes") }

    @objc func searchChanged(_ field: NSSearchField) {
        let q = field.stringValue
        if onFamilyPage { callPage("window.FamilyDinnersApp && FamilyDinnersApp.setSearch(\(jsString(q)))") }
        else { pendingSearch = q; webView.load(URLRequest(url: homeURL)) }
    }
    @objc func recipeModeChanged() {
        let i = modeControl.selectedSegment
        guard i >= 0 && i < recipeModes.count else { return }
        setRecipeMode(recipeModes[i].id)
    }
    @objc func recipeModeMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { setRecipeMode(id) }
    }
    func setRecipeMode(_ id: String) {
        currentRecipeMode = id
        if currentView != "recipes" { show(view: "recipes") }
        callPage("window.FamilyDinnersApp && FamilyDinnersApp.setRecipeMode && FamilyDinnersApp.setRecipeMode(\(jsString(id)))")
        updateControls()
    }

    // Opens a recipe in its own window, or brings it forward if it's already open.
    func openRecipeWindow(_ body: [String: Any]) {
        guard let file = body["file"] as? String, !file.isEmpty else { return }
        if let existing = recipeWindows[file] { existing.showWindow(nil); return }
        let wc = RecipeWindowController(file: file, name: body["name"] as? String ?? "", home: homeURL)
        wc.onClose = { [weak self] in self?.recipeWindows[file] = nil }
        recipeWindows[file] = wc
        if let w = wc.window {
            if let last = NSApp.windows.last(where: { $0 !== w && $0.isVisible && $0 !== window }) {
                w.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
            } else {
                let f = window.frame
                w.setFrameTopLeftPoint(NSPoint(x: min(f.maxX - 200, f.minX + f.width * 0.45), y: f.maxY - 60))
            }
        }
        wc.showWindow(nil)
    }

    @objc func setSort(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        currentSort = id
        callPage("window.FamilyDinnersApp && FamilyDinnersApp.setSort(\(jsString(id)))")
    }

    // MARK: Right-click menus (the page describes the items; macOS draws the menu)
    func showContextMenu(_ body: [String: Any]) {
        guard let items = body["items"] as? [[String: Any]] else { return }
        let menu = contextMenu(items, recipeId: body["id"] as? String ?? "")
        let point = webView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        menu.popUp(positioning: nil, at: point, in: webView)
    }
    func contextMenu(_ items: [[String: Any]], recipeId: String) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for it in items {
            if it["separator"] as? Bool == true { menu.addItem(.separator()); continue }
            let mi = NSMenuItem(title: it["title"] as? String ?? "", action: #selector(contextAction(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = ["action": it["action"] as? String ?? "", "arg": it["arg"] as? String ?? "", "id": recipeId]
            mi.isEnabled = it["enabled"] as? Bool ?? true
            if let sym = it["symbol"] as? String { mi.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil) }
            if let sub = it["submenu"] as? [[String: Any]] {
                mi.action = nil
                mi.submenu = contextMenu(sub, recipeId: recipeId)
            }
            menu.addItem(mi)
        }
        return menu
    }
    @objc func contextAction(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? [String: String],
              let data = try? JSONSerialization.data(withJSONObject: d),
              let json = String(data: data, encoding: .utf8) else { return }
        callPage("window.FamilyDinnersApp && FamilyDinnersApp.menuAction(\(json))")
    }

    @objc func findRecipes() {
        guard let item = searchItem else { return }
        item.beginSearchInteraction()
        window.makeFirstResponder(item.searchField)
    }
    @objc func switchPerson() {
        if onFamilyPage { callPage("window.FamilyDinnersApp && FamilyDinnersApp.switchUser()") }
    }

    func webView(_ webView: WKWebView, didFinish nav: WKNavigation!) {
        if !onFamilyPage {
            // Recipe pages: no tab is selected, but the controls still work (they bring you back).
            segmented.selectedSegment = -1
            setSidebar(available: false)
            updateControls()
            return
        }
        // Don't start with a field focused (WebKit would pop open the date picker).
        callPage("document.activeElement && document.activeElement !== document.body && document.activeElement.blur()")
        if let v = pendingView { pendingView = nil; callPage("window.FamilyDinnersApp && FamilyDinnersApp.setView(\(jsString(v)))") }
        if let q = pendingSearch { pendingSearch = nil; callPage("window.FamilyDinnersApp && FamilyDinnersApp.setSearch(\(jsString(q)))") }
    }

    // MARK: Appearance
    func applyAppearance(_ choice: String) {
        switch choice {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        UserDefaults.standard.set(choice, forKey: "appearance")
    }
    @objc func setAppearance(_ sender: NSMenuItem) {
        applyAppearance(sender.representedObject as? String ?? "system")
    }

    // MARK: Navigation policy
    // Keep the family site in the app; open anything else in the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        let isSite = url.host == homeURL.host && url.path.hasPrefix(homeURL.path.hasSuffix("/") ? String(homeURL.path.dropLast()) : homeURL.path)
        if ["about", "blob", "data"].contains(url.scheme ?? "") || isSite || action.targetFrame?.isMainFrame == false {
            return decisionHandler(.allow)
        }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith c: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.host == homeURL.host { webView.load(action.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFail nav: WKNavigation!, withError error: Error) { showOffline(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) { showOffline(error) }

    func showOffline(_ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled { return }
        let html = """
        <html><body style="font-family:-apple-system;background:Canvas;color:CanvasText;color-scheme:light dark;display:flex;align-items:center;justify-content:center;height:100vh;margin:0">
        <div style="text-align:center"><h2>Can't reach \(appName)</h2><p>Check your internet connection, then press ⌘R to try again.</p></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: JavaScript dialogs and file picking
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK")
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn) }
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = prompt
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = defaultText ?? ""
        a.accessoryView = f; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn ? f.stringValue : nil) }
    }
    func webView(_ webView: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.beginSheetModal(for: window) { r in completionHandler(r == .OK ? panel.urls : nil) }
    }

    // MARK: Menu commands
    @objc func goHome() { webView.load(URLRequest(url: homeURL)) }
    @objc func reload() { if webView.url?.host != homeURL.host { goHome() } else { webView.reload() } }
    @objc func goBack() { webView.goBack() }
    @objc func goForward() { webView.goForward() }
    @objc func zoomIn() { webView.pageZoom += 0.1 }
    @objc func zoomOut() { webView.pageZoom = max(0.5, webView.pageZoom - 0.1) }
    @objc func zoomReset() { webView.pageZoom = 1.0 }
    @objc func openInBrowser() { NSWorkspace.shared.open(webView.url?.host == homeURL.host ? webView.url! : homeURL) }

    // ---- Update check ----
    // The site updates by itself; this only covers new versions of the app.
    // It asks GitHub for the latest "mac-app-vX.Y" release and, when it's
    // newer than this copy, offers to download it.
    @objc func checkForUpdatesMenu() { checkForUpdates(userAsked: true) }

    func checkForUpdates(userAsked: Bool) {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/jamesmcelroy/meal-planning/releases?per_page=20")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            var latest: (version: String, page: URL, zip: URL?, notes: String)?
            if let data, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for r in list where (r["draft"] as? Bool) != true && (r["prerelease"] as? Bool) != true {
                    guard let tag = r["tag_name"] as? String, tag.hasPrefix("mac-app-v"),
                          let page = (r["html_url"] as? String).flatMap(URL.init(string:)) else { continue }
                    let v = String(tag.dropFirst("mac-app-v".count))
                    if latest == nil || Self.isNewer(v, than: latest!.version) {
                        let zip = (r["assets"] as? [[String: Any]])?
                            .first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
                            .flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
                        latest = (v, page, zip, r["body"] as? String ?? "")
                    }
                }
            }
            DispatchQueue.main.async { self?.showUpdateResult(latest, current: current, userAsked: userAsked) }
        }.resume()
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func showUpdateResult(_ latest: (version: String, page: URL, zip: URL?, notes: String)?, current: String, userAsked: Bool) {
        let alert = NSAlert()
        guard let latest else {
            if userAsked { alert.messageText = "Couldn't check for updates"; alert.informativeText = "Check your internet connection and try again."; alert.runModal() }
            return
        }
        guard Self.isNewer(latest.version, than: current) else {
            if userAsked { alert.messageText = "You're up to date"; alert.informativeText = "\(appName) \(current) is the newest version."; alert.runModal() }
            return
        }
        let skipKey = "skippedUpdateVersion"
        if !userAsked && UserDefaults.standard.string(forKey: skipKey) == latest.version { return }
        alert.messageText = "A new version of \(appName) is available"
        var info = "Version \(latest.version) is ready (you have \(current))."
        let notes = latest.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { info += "\n\n" + String(notes.prefix(600)) }
        info += "\n\nAfter it downloads, quit this app, then drag the new app into Applications and replace the old one. If your Mac says it can't be opened, go to System Settings > Privacy & Security and click Open Anyway."
        alert.informativeText = info
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if !userAsked { alert.addButton(withTitle: "Skip This Version") }
        let r = alert.runModal()
        if r == .alertFirstButtonReturn { NSWorkspace.shared.open(latest.zip ?? latest.page) }
        else if r == .alertThirdButtonReturn { UserDefaults.standard.set(latest.version, forKey: skipKey) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(setAppearance(_:)) {
            item.state = (item.representedObject as? String) == (UserDefaults.standard.string(forKey: "appearance") ?? "system") ? .on : .off
        }
        if item.action == #selector(recipeModeMenu(_:)) {
            item.state = (item.representedObject as? String) == currentRecipeMode ? .on : .off
            return currentUser != nil
        }
        if item.action == #selector(setSort(_:)) {
            item.state = (item.representedObject as? String) == currentSort ? .on : .off
            return currentUser != nil && currentView == "recipes" && onFamilyPage
        }
        if [#selector(showMealPlan), #selector(showVote), #selector(showRecipes), #selector(findRecipes), #selector(switchPerson)].contains(item.action) {
            return currentUser != nil
        }
        return true
    }

    func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(); let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }; top.submenu = m; main.addItem(top)
        }
        func item(_ t: String, _ s: Selector, _ k: String, _ mods: NSEvent.ModifierFlags = .command, mine: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mods
            if mine { i.target = self }; return i
        }
        func appearance(_ t: String, _ v: String) -> NSMenuItem {
            let i = item(t, #selector(setAppearance(_:)), "", mine: true); i.representedObject = v; return i
        }
        add(appName, [
            item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            item("Check for Updates…", #selector(checkForUpdatesMenu), "", mine: true),
            .separator(),
            item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")])
        add("File", [
            item("Switch Person…", #selector(switchPerson), "p", [.command, .shift], mine: true),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w")])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Find Recipes…", #selector(findRecipes), "f", mine: true)])
        let appearanceMenu = NSMenu(title: "Appearance")
        [appearance("Use System Setting", "system"), appearance("Light", "light"), appearance("Dark", "dark")].forEach { appearanceMenu.addItem($0) }
        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: ""); appearanceItem.submenu = appearanceMenu
        let sortMenu = NSMenu(title: "Sort By")
        for o in sortOptions {
            let i = item(o.title, #selector(setSort(_:)), "", mine: true); i.representedObject = o.id; sortMenu.addItem(i)
        }
        let sortMenuItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: ""); sortMenuItem.submenu = sortMenu
        let modeItems = recipeModes.enumerated().map { (i, m) -> NSMenuItem in
            let it = item("Recipes as \(m.title)", #selector(recipeModeMenu(_:)), "\(i + 1)", [.command, .option], mine: true)
            it.representedObject = m.id; return it
        }
        add("View", [
            item("Show Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]), .separator(),
            item("Meal Plan", #selector(showMealPlan), "1", mine: true),
            item("Vote", #selector(showVote), "2", mine: true),
            item("Recipes", #selector(showRecipes), "3", mine: true), .separator()] + modeItems + [
            sortMenuItem, .separator(),
            appearanceItem, .separator(),
            item("Reload", #selector(reload), "r", mine: true), .separator(),
            item("Actual Size", #selector(zoomReset), "0", mine: true),
            item("Zoom In", #selector(zoomIn), "=", mine: true),
            item("Zoom Out", #selector(zoomOut), "-", mine: true), .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        add("Go", [
            item("Home", #selector(goHome), "h", [.command, .shift], mine: true),
            item("Back", #selector(goBack), "[", mine: true),
            item("Forward", #selector(goForward), "]", mine: true), .separator(),
            item("Open in Browser", #selector(openInBrowser), "o", [.command, .shift], mine: true)])
        let windowMenu = NSMenu(title: "Window")
        [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
         item("Zoom", #selector(NSWindow.performZoom(_:)), "")].forEach { windowMenu.addItem($0) }
        let wi = NSMenuItem(); wi.submenu = windowMenu; main.addItem(wi)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
