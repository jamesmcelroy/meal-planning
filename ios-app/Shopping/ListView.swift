import SwiftUI

/// Places the Shopping tab pushes to from its More menu.
enum ShoppingPage: Hashable { case regulars, stores }

/// The Shopping tab (Figma 8, 8b, 8c): grouped by kind of food in the store's aisle order,
/// collapsible sections, selection circles, aisle as detail text, swipe for Have It and Aisle.
struct ListView: View {
    @Environment(AppModel.self) private var model
    @State private var aisleEntry: Entry?
    @State private var adding = false
    @State private var scanning = false
    @State private var anyListMessage: String?
    @State private var choosingList = false
    @State private var managingPantry = false
    @State private var showDinners = false
    @State private var path: [ShoppingPage] = []
    @AppStorage("shopping.collapsed") private var collapsedText = "Usually on hand"

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let e = model.errorMessage {
                    Section { Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) }
                }
                ForEach(model.sections) { section in
                    Section(isExpanded: expanded(section.title)) {
                        ForEach(section.entries) { e in
                            EntryRow(entry: e, onAisle: { aisleEntry = e })
                        }
                    } header: {
                        Text(section.title)
                            .accessibilityHint(isCollapsed(section.title) ? "Collapsed. Double-tap to show its items." : "Double-tap to hide its items.")
                    }
                }
                if !model.pantryEntries.isEmpty {
                    Section(isExpanded: expanded("Usually on hand")) {
                        ForEach(model.pantryEntries) { e in
                            AdaptiveStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title)
                                    Text(e.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button("Need It") { model.needIt(e) }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Need \(e.title)")
                                    .accessibilityInputLabels(["Need It", "Need \(e.title)"])
                            }
                            .contextMenu {
                                Button("Always Put on the List", systemImage: "pin") { model.alwaysOnList(e) }
                            }
                        }
                    } header: {
                        Text("Usually on hand · \(model.pantryEntries.count)")
                    }
                }
                if model.loaded && model.toBuy.isEmpty {
                    ContentUnavailableView("Nothing to buy yet", systemImage: "cart",
                                           description: Text("Plan dinners on the Meal Plan, or add regulars."))
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Shopping")
            .subtitle(summary)
            .refreshable { await model.refresh() }
            .overlay { if !model.loaded && model.errorMessage == nil { ProgressView("Loading the list") } }
            .navigationDestination(for: ShoppingPage.self) { page in
                switch page {
                case .regulars: RegularsView()
                case .stores: StoresView()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add an Item", systemImage: "plus") { adding = true }
                        .accessibilityInputLabels(["Add", "Add an Item"])
                    Menu {
                        Button("Add an Item", systemImage: "plus") { adding = true }
                        Button("Scan a Pantry Item", systemImage: "barcode.viewfinder") { scanning = true }
                        Divider()
                        Button("Regulars…", systemImage: "basket") { path.append(.regulars) }
                        Button("Stores…", systemImage: "storefront") { path.append(.stores) }
                        Button("Manage Pantry…", systemImage: "cabinet") { managingPantry = true }
                        Button("Dinners on the List…", systemImage: "fork.knife") { showDinners = true }
                        Divider()
                        Button("Send to AnyList", systemImage: "square.and.arrow.up") { Task { await sendToAnyList() } }
                        Button("Done Shopping", systemImage: "checkmark.circle") { model.clearBought() }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                    .accessibilityInputLabels(["More"])
                }
            }
            .sheet(item: $aisleEntry) { e in
                if let store = model.currentStore { AisleSheet(entry: e, store: store) }
            }
            .sheet(isPresented: $adding) { AddItemSheet() }
            .sheet(isPresented: $scanning) { ScanSheet() }
            .sheet(isPresented: $managingPantry) { PantrySheet() }
            .sheet(isPresented: $showDinners) { DinnersSheet() }
            .sheet(isPresented: $choosingList) { ReminderListPicker { Task { await sendToAnyList() } } }
            .alert(anyListMessage ?? "", isPresented: Binding(get: { anyListMessage != nil }, set: { if !$0 { anyListMessage = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private var collapsed: Set<String> { Set(collapsedText.split(separator: "|").map(String.init)) }
    /// Sections are remembered by their kind of food ("Produce"), not the aisles in the title.
    private func base(_ title: String) -> String { title.components(separatedBy: " · ").first ?? title }
    private func isCollapsed(_ title: String) -> Bool { collapsed.contains(base(title)) }
    private func expanded(_ title: String) -> Binding<Bool> {
        Binding(get: { !isCollapsed(title) }, set: { open in
            var c = collapsed
            if open { c.remove(base(title)) } else { c.insert(base(title)) }
            collapsedText = c.sorted().joined(separator: "|")
        })
    }

    /// "Hannaford, Exit 6 Nashua · 9 items"
    private var summary: String {
        let left = model.remainingCount
        let items = "\(left) item\(left == 1 ? "" : "s")" + (left < model.toBuy.count ? " left" : "")
        return [model.currentStore?.name, items].compactMap { $0 }.joined(separator: " · ")
    }

    private func sendToAnyList() async {
        guard await AnyListExport.requestAccess() else {
            anyListMessage = "Allow Reminders access in Settings to send items to AnyList."
            return
        }
        guard let list = AnyListExport.chosenList else { choosingList = true; return }
        let items = model.toBuy.filter { !model.isBought($0.key) && model.sent[$0.key] == nil }
        guard !items.isEmpty else { anyListMessage = "Everything on the list was already sent."; return }
        do {
            let n = try AnyListExport.send(items.map(\.title), to: list)
            model.markSent(items.map(\.key))
            anyListMessage = "Sent \(n) items to \(list.title). AnyList picks them up from Reminders."
        } catch {
            anyListMessage = error.localizedDescription
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    let onAisle: () -> Void

    var body: some View {
        let bought = model.isBought(entry.key)
        let aisle = model.aisle(of: entry.key)
        let atStore = model.currentStore != nil
        AdaptiveStack {
            Button { model.toggleBought(entry) } label: {
                HStack(spacing: 12) {
                    Image(systemName: bought ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(bought ? Color.accentColor : Color.secondary)
                    if let s = entry.imageURL, let url = URL(string: s) {
                        AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(width: 36, height: 36)
                            .clipShape(.rect(cornerRadius: 6, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .strikethrough(bought)
                            .foregroundStyle(bought ? .secondary : .primary)
                        let detail = [entry.detail, atStore && aisle == nil ? "no aisle yet" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    if let aisle { Text(AppModel.aisleName(aisle)).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(bought ? [.isButton, .isSelected] : .isButton)
            .accessibilityValue(bought ? "in the cart" : "")
            .accessibilityHint(bought ? "Double-tap to take it out of the cart." : "Double-tap to check it off.")
            if atStore && aisle == nil {
                Button(action: onAisle) {
                    Image(systemName: "info.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Set aisle for \(entry.title)")
                .accessibilityInputLabels(["Info", "Set aisle"])
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Have It", systemImage: "house") { model.haveIt(entry) }.tint(.indigo)
            if atStore { Button("Aisle", systemImage: "signpost.right", action: onAisle).tint(.blue) }
        }
        .contextMenu {
            Button("We Have It", systemImage: "house") { model.haveIt(entry) }
            if atStore { Button("Set Aisle…", systemImage: "signpost.right", action: onAisle) }
        }
        .accessibilityActions {
            Button("We Have It") { model.haveIt(entry) }
            if atStore { Button("Set Aisle") { onAisle() } }
        }
    }
}

/// Which of the week's dinners go on the list (moved here from the top of the list).
struct DinnersSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.dinners) { d in
                        Toggle(isOn: Binding(get: { !model.skipped.contains(d.dateKey) }, set: { model.setSkipped(d, !$0) })) {
                            VStack(alignment: .leading) {
                                Text(d.recipe.name)
                                Text(d.dayLabel).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("Turn a dinner off to leave its ingredients off the list, such as when you already have them.")
                }
                if model.dinners.isEmpty {
                    ContentUnavailableView("No dinners planned", systemImage: "fork.knife",
                                           description: Text("Dinners on the Meal Plan for the next 7 days show up here."))
                }
            }
            .navigationTitle("Dinners on the List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
