import SwiftUI
import EventKit

/// Set Aisle (Figma 9): the aisle number with the number pad up, a camera button beside it that
/// reads the aisle sign live, and an optional aisle name. Departments (Produce, Back wall) too.
struct AisleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    let store: Store
    @State private var aisle = ""
    @State private var sign = ""
    @State private var scanningSign = false
    @State private var readNote: String?
    @FocusState private var numberFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Aisle number", text: $aisle, prompt: Text("Type it, or tap the camera"))
                            .keyboardType(.numberPad)
                            .focused($numberFocused)
                        Button { scanningSign = true } label: {
                            Image(systemName: "camera").font(.title3).frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Scan the aisle sign")
                        .accessibilityInputLabels(["Camera", "Scan sign", "Scan the aisle sign"])
                    }
                } header: {
                    Text("Aisle number")
                } footer: {
                    if let readNote { Text(readNote) }
                    else { Text("The whole family shares this map. Next time anyone shops at \(store.name), it sorts into this aisle.") }
                }
                Section("Aisle name (optional)") {
                    TextField("Aisle name (optional)", text: $sign, prompt: Text("Canned Goods"))
                }
                Section {
                    Picker("Or a department", selection: Binding(
                        get: { AppModel.departments.contains(aisle) ? aisle : "" },
                        set: { if !$0.isEmpty { aisle = $0 } })) {
                        Text("None").tag("")
                        ForEach(AppModel.departments, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            .navigationTitle(entry.title)
            .subtitle(store.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        model.setAisle(key: entry.key, store: store, aisle: aisle, sign: sign)
                        dismiss()
                    }
                    .accessibilityInputLabels(["Save", "Done"])
                    .disabled(aisle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                let map = model.aisles[store.id]
                aisle = map?.items[entry.key] ?? ""
                sign = map?.signs[aisle] ?? ""
                numberFocused = true
            }
            .onChange(of: aisle) { _, new in
                if sign.isEmpty, let known = model.aisles[store.id]?.signs[new] { sign = known }
            }
            .fullScreenCover(isPresented: $scanningSign) {
                SignScanSheet { result in
                    if let a = result.aisle { aisle = a }
                    if let s = result.sign { sign = s }
                    readNote = (result.aisle == nil && result.sign == nil)
                        ? "Couldn't read the sign. Try again closer, or type it."
                        : "Filled in from the sign. Check it before saving."
                    AccessibilityNotification.Announcement(readNote ?? "").post()
                }
            }
        }
    }
}

/// New Regular (Figma 8e, 8e-2 to 8e-4): Item, Add to this week's list, then every category at once
/// with a checkmark, A to Z (Other last) or in the current store's walking order with its aisles.
struct AddItemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "Other"
    @State private var onList = true
    @AppStorage("newRegular.categoryOrder") private var order = "az"

    /// Category -> the aisles its mapped items are in at the current store, in walking order.
    private var aislesByCategory: [String: [String]] {
        guard let store = model.currentStore, let map = model.aisles[store.id] else { return [:] }
        var out: [String: [String]] = [:]
        for (key, aisle) in map.items {
            let cat = model.regulars.first { $0.key == key }?.category ?? ShoppingCategory.of(key)
            if !(out[cat] ?? []).contains(aisle) { out[cat, default: []].append(aisle) }
        }
        return out.mapValues { $0.sorted { AppModel.aisleOrder($0) < AppModel.aisleOrder($1) } }
    }
    /// "Aisle 1", "Aisles 5 to 8", "Aisles 9 and 10", "Back wall"
    private func aisleText(_ list: [String]) -> String? {
        guard let first = list.first, let last = list.last else { return nil }
        if list.count == 1 { return AppModel.aisleName(first) }
        let numbers = first.first?.isNumber == true && last.first?.isNumber == true
        if numbers { return "Aisles \(first) " + (list.count == 2 ? "and" : "to") + " \(last)" }
        return AppModel.aisleName(first) + " to " + AppModel.aisleName(last)
    }
    private var categories: [String] {
        let all = AppModel.regularCategories.filter { $0 != "Other" }
        if order == "store" {
            let a = aislesByCategory
            return all.sorted {
                (a[$0]?.first.map(AppModel.aisleOrder) ?? 20_000, $0) < (a[$1]?.first.map(AppModel.aisleOrder) ?? 20_000, $1)
            } + ["Other"]
        }
        return all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } + ["Other"]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Item", text: $name)
                    Toggle("Add to this week's list", isOn: $onList)
                }
                Section {
                    Picker("Order", selection: $order) {
                        Text("A to Z").tag("az")
                        Text(model.currentStore.map { $0.name.components(separatedBy: ",").first ?? $0.name }.map { $0 + " order" } ?? "Store order").tag("store")
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("Category order")
                }
                Section {
                    let aisles = order == "store" ? aislesByCategory : [:]
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { c in
                            if let a = aisles[c].flatMap(aisleText) {
                                LabeledContent(c, value: a).tag(c)
                            } else {
                                Text(c).tag(c)
                            }
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Category")
                }
            }
            .navigationTitle("New Regular")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { model.addRegular(name: name, category: category, onList: onList); dismiss() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Scan a package's barcode live (no photo needed) to find the exact product, which goes on
/// the list as a regular. No barcode, or no match: photograph the label and it's read on the phone.
struct ScanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = BarcodeScanner.isAvailable
    @State private var photographing = false
    @State private var working = false
    @State private var product = Product()
    @State private var found = false
    @State private var note: String?
    @State private var category = "Pantry"

    var body: some View {
        NavigationStack {
            Group {
                if scanning {
                    BarcodeScanner { code in Task { await lookup(code) } }
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 12) {
                                Text("Point the camera at the barcode. The item fills in from Open Food Facts, or from UPCitemdb if it isn't found there.")
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16).padding(.vertical, 8)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                                    .padding(.horizontal)
                                Button("Photograph the Label Instead", systemImage: "camera") {
                                    scanning = false; photographing = true
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            }
                            .padding(.bottom, 32)
                        }
                } else {
                    form
                }
            }
            .navigationTitle("Pantry Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { model.addProduct(product, category: category); dismiss() }
                        .accessibilityInputLabels(["Add", "Add to List"])
                        .disabled(!found || (product.name.isEmpty && product.brand.isEmpty))
                }
            }
            .fullScreenCover(isPresented: $photographing) {
                CameraPicker { image in Task { await readLabel(image) } }.ignoresSafeArea()
            }
            .onAppear { if !BarcodeScanner.isAvailable && !found { photographing = true } }
        }
    }

    private var form: some View {
        Form {
            if working {
                HStack { ProgressView(); Text("Looking up the product…") }
            }
            if found {
                if let s = product.imageURL, let url = URL(string: s) {
                    Section {
                        HStack(spacing: 12) {
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image): image.resizable().scaledToFit()
                                case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
                                default: ProgressView()
                                }
                            }
                            .frame(width: 72, height: 72)
                            .accessibilityLabel("Package of " + [product.brand, product.name, product.size].filter { !$0.isEmpty }.joined(separator: " "))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(product.name.isEmpty ? product.brand : product.name).font(.headline)
                                Text([product.brand, product.size].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                            }
                        }
                    } footer: {
                        if product.source.hasPrefix("Open Food Facts") { Text("Picture from Open Food Facts") }
                        else if product.source == "UPCitemdb" { Text("Picture from UPCitemdb") }
                    }
                }
                Section {
                    TextField("Brand", text: $product.brand)
                    TextField("Product and variety", text: $product.name)
                    TextField("Size", text: $product.size)
                    Picker("Category", selection: $category) {
                        ForEach(AppModel.regularCategories, id: \.self) { Text($0) }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let note { Text(note) }
                        if let code = product.barcode {
                            Text("Barcode \(code)" + (product.source.isEmpty ? "" : " · found on \(product.source.replacingOccurrences(of: " (CC BY-SA)", with: ""))"))
                        }
                    }
                }
            }
            Section {
                if BarcodeScanner.isAvailable {
                    Button("Scan Another Barcode", systemImage: "barcode.viewfinder") { found = false; scanning = true }
                }
                Button("Photograph the Label", systemImage: "camera") { photographing = true }
            }
        }
    }

    private func lookup(_ code: String) async {
        scanning = false
        working = true; found = false; note = nil
        if let p = await ProductLookup.lookup(code) {
            product = p
        } else {
            product = Product(barcode: code, source: "")
            note = "This barcode isn't in the product databases. Type the details, or photograph the label."
        }
        found = true
        working = false
    }

    private func readLabel(_ image: UIImage) async {
        working = true; found = false; note = nil
        let photo = await ProductLookup.readPhoto(image)
        if let code = photo.barcode, let p = await ProductLookup.lookup(code) {
            product = p
        } else {
            let keep = product.barcode
            product = ProductLookup.guess(from: photo.labelLines, barcode: photo.barcode ?? keep)
            note = "Read from the label. Check the details before adding."
        }
        found = true
        working = false
    }
}

/// Which Reminders list AnyList imports from (Figma 8j): one tap picks it, with a checkmark.
struct ReminderListPicker: View {
    @Environment(\.dismiss) private var dismiss
    let onChosen: () -> Void

    var body: some View {
        let chosen = AnyListExport.chosenList?.calendarIdentifier
        NavigationStack {
            List {
                Section {
                    ForEach(AnyListExport.lists, id: \.calendarIdentifier) { list in
                        Button {
                            AnyListExport.chosenList = list
                            dismiss()
                            onChosen()
                        } label: {
                            HStack {
                                Text(list.title).foregroundStyle(.primary)
                                Spacer()
                                if list.calendarIdentifier == chosen { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                        }
                        .accessibilityAddTraits(list.calendarIdentifier == chosen ? .isSelected : [])
                    }
                } footer: {
                    Text("Pick the Reminders list that AnyList imports from. The app remembers it, so you only pick once.")
                }
            }
            .navigationTitle("Reminders List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

