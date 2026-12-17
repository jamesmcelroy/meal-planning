import SwiftUI

struct ListView: View {
    @Environment(AppModel.self) private var model
    @State private var aisleEntry: Entry?
    @State private var adding = false
    @State private var scanning = false
    @State private var anyListMessage: String?
    @State private var choosingList = false
    @State private var managingPantry = false
    @State private var showRegulars = false
    @State private var showStores = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                if let e = model.errorMessage {
                    Section { Text(e).font(.footnote).foregroundStyle(.red) }
                }
                if !model.dinners.isEmpty {
                    Section {
                        DisclosureGroup("Dinners this week (\(model.dinners.count - model.dinners.filter { model.skipped.contains($0.dateKey) }.count))") {
                            ForEach(model.dinners) { d in
                                Toggle(isOn: Binding(get: { !model.skipped.contains(d.dateKey) },
                                                     set: { model.setSkipped(d, !$0) })) {
                                    VStack(alignment: .leading) {
                                        Text(d.recipe.name)
                                        Text(d.dayLabel).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.entries) { e in
                            EntryRow(entry: e, onAisle: { aisleEntry = e })
                        }
                    }
                }
                if !model.pantryEntries.isEmpty {
                    Section {
                        ForEach(model.pantryEntries) { e in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(e.title)
                                    Text(e.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Need It") { model.needIt(e) }.buttonStyle(.borderless)
                            }
                            .contextMenu {
                                Button("Always Put on the List", systemImage: "pin") { model.alwaysOnList(e) }
                            }
                        }
                    } header: {
                        Text("Pantry · usually on hand")
                    } footer: {
                        Text("Not on the list unless you need them. Tap Need It to add one.")
                    }
                }
                if model.loaded && model.toBuy.isEmpty {
                    ContentUnavailableView("Nothing to buy yet", systemImage: "cart",
                                           description: Text("Plan dinners in Family Dinners, or add regulars."))
                }
            }
            .navigationTitle("Shopping")
            .refreshable { await model.refresh() }
            .overlay { if !model.loaded && model.errorMessage == nil { ProgressView() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Store", selection: $model.chosenStoreID) {
                            Text(model.nearbyStore.map { "Automatic (\($0.name))" } ?? "Automatic").tag(String?.none)
                            ForEach(model.stores) { s in Text(s.name).tag(Optional(s.id)) }
                        }
                    } label: {
                        Label(model.currentStore?.name ?? "No store", systemImage: "location")
                            .labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Add an Item", systemImage: "plus") { adding = true }
                        Button("Scan a Pantry Item", systemImage: "barcode.viewfinder") { scanning = true }
                        Button("Send to AnyList", systemImage: "square.and.arrow.up") { Task { await sendToAnyList() } }
                        Button("Manage Pantry…", systemImage: "cabinet") { managingPantry = true }
                        Button("Regulars…", systemImage: "basket") { showRegulars = true }
                        Button("Stores…", systemImage: "storefront") { showStores = true }
                        Divider()
                        Button("Done Shopping", systemImage: "checkmark.circle") { model.clearBought() }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $aisleEntry) { e in
                if let store = model.currentStore { AisleSheet(entry: e, store: store) }
            }
            .sheet(isPresented: $adding) { AddItemSheet() }
            .sheet(isPresented: $scanning) { ScanSheet() }
            .sheet(isPresented: $managingPantry) { PantrySheet() }
            .sheet(isPresented: $showRegulars) { RegularsView() }
            .sheet(isPresented: $showStores) { StoresView() }
            .sheet(isPresented: $choosingList) { ReminderListPicker { Task { await sendToAnyList() } } }
            .alert(anyListMessage ?? "", isPresented: Binding(get: { anyListMessage != nil }, set: { if !$0 { anyListMessage = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private var summary: String {
        let left = "\(model.remainingCount) of \(model.toBuy.count) left to buy."
        if let s = model.currentStore {
            return "At \(s.name), sorted by aisle. " + left
        }
        return left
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
        HStack(spacing: 12) {
            Button { model.toggleBought(entry) } label: {
                Image(systemName: bought ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(bought ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(bought ? "Bought" : "Not bought")
            if let s = entry.imageURL, let url = URL(string: s) {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                    .frame(width: 36, height: 36)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .strikethrough(bought)
                    .foregroundStyle(bought ? .secondary : .primary)
                if !entry.detail.isEmpty {
                    Text(entry.detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.currentStore != nil, model.aisle(of: entry.key) == nil {
                Button("Set Aisle", action: onAisle).buttonStyle(.borderless)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Have It", systemImage: "house") { model.haveIt(entry) }.tint(.indigo)
        }
        .swipeActions(edge: .leading) {
            if model.currentStore != nil {
                Button("Aisle", systemImage: "signpost.right", action: onAisle).tint(.blue)
            }
        }
        .contextMenu {
            if model.currentStore != nil { Button("Set Aisle", systemImage: "signpost.right", action: onAisle) }
            Button("We Have It", systemImage: "house") { model.haveIt(entry) }
        }
    }
}
