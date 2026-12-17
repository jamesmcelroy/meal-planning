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

extension NSToolbarItem.Identifier {
    static let views = NSToolbarItem.Identifier("views")
    static let search = NSToolbarItem.Identifier("search")
    static let person = NSToolbarItem.Identifier("person")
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

    func applicationDidFinishLaunching(_ note: Notification) {
        // For testing a local copy: launch with  -homeURL http://localhost:PORT/
        if let s = UserDefaults.standard.string(forKey: "homeURL"), let u = URL(string: s) { homeURL = u }
        applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "system")
        buildMenu()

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

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = appName
        window.minSize = NSSize(width: 900, height: 600)
        window.contentView = webView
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
        [.flexibleSpace, .views, .flexibleSpace, .search, .person]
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
        window?.subtitle = ""
    }

    // MARK: Page bridge
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        currentView = body["view"] as? String ?? currentView
        currentUser = body["user"] as? String
        if let s = body["search"] as? String, let field = searchItem?.searchField,
           field.currentEditor() == nil, field.stringValue != s { field.stringValue = s }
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

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(setAppearance(_:)) {
            item.state = (item.representedObject as? String) == (UserDefaults.standard.string(forKey: "appearance") ?? "system") ? .on : .off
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
        add("View", [
            item("Meal Plan", #selector(showMealPlan), "1", mine: true),
            item("Vote", #selector(showVote), "2", mine: true),
            item("Recipes", #selector(showRecipes), "3", mine: true), .separator(),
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
