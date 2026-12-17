import SwiftUI
import EventKit

/// Where an item is in this store: type the aisle, pick a department, or photograph the aisle sign.
struct AisleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    let store: Store
    @State private var aisle = ""
    @State private var sign = ""
    @State private var photographing = false
    @State private var reading = false
    @State private var readNote: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Store") { Text(store.name) }
                Section {
                    TextField("Aisle number", text: $aisle)
                        .keyboardType(.numbersAndPunctuation)
                    Picker("Or a department", selection: Binding(
                        get: { AppModel.departments.contains(aisle) ? aisle : "" },
                        set: { if !$0.isEmpty { aisle = $0 } })) {
                        Text("None").tag("")
                        ForEach(AppModel.departments, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Aisle sign, such as Pasta, Rice", text: $sign)
                } header: {
                    Text("Where is it?")
                } footer: {
                    Text("The whole family shares this map. Next time anyone shops at \(store.name), \(entry.title.lowercased()) sorts into this aisle.")
                }
                Section {
                    Button("Photograph the Aisle Sign", systemImage: "camera") { photographing = true }
                    if reading { HStack { ProgressView(); Text("Reading the sign…") } }
                } footer: {
                    if let readNote { Text(readNote) }
                }
            }
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setAisle(key: entry.key, store: store, aisle: aisle, sign: sign)
                        dismiss()
                    }
                    .disabled(aisle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                let map = model.aisles[store.id]
                aisle = map?.items[entry.key] ?? ""
                sign = map?.signs[aisle] ?? ""
            }
            .onChange(of: aisle) { _, new in
                if sign.isEmpty, let known = model.aisles[store.id]?.signs[new] { sign = known }
            }
            .fullScreenCover(isPresented: $photographing) {
                CameraPicker { image in
                    reading = true
                    Task {
                        let r = await SignReader.read(image)
                        if let a = r.aisle { aisle = a }
                        if let s = r.sign { sign = s }
                        readNote = (r.aisle == nil && r.sign == nil)
                            ? "Couldn't read the sign. Try again closer, or type it."
                            : "Filled in from the photo. Check it before saving."
                        reading = false
                    }
                }
                .ignoresSafeArea()
            }
        }
    }
}

struct AddItemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "Other"
    @State private var onList = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("Item", text: $name)
                Picker("Category", selection: $category) {
                    ForEach(AppModel.regularCategories, id: \.self) { Text($0) }
                }
                Toggle("Add to this week's list", isOn: $onList)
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
                                Text("Point the camera at the barcode.")
                                    .padding(.horizontal, 16).padding(.vertical, 8)
                                    .background(.regularMaterial, in: Capsule())
                                Button("Photograph the Label Instead", systemImage: "camera") {
                                    scanning = false; photographing = true
                                }
                                .buttonStyle(.borderedProminent)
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
                    Button("Add to List") { model.addProduct(product, category: category); dismiss() }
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
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image): image.resizable().scaledToFit()
                            case .failure: Label("No picture available", systemImage: "photo").foregroundStyle(.secondary)
                            default: ProgressView()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 180)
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
                        if let code = product.barcode { Text("Barcode \(code)") }
                        if !product.source.isEmpty { Text("Details from \(product.source).") }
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

/// Which Reminders list AnyList imports from.
struct ReminderListPicker: View {
    @Environment(\.dismiss) private var dismiss
    let onChosen: () -> Void

    var body: some View {
        NavigationStack {
            List(AnyListExport.lists, id: \.calendarIdentifier) { list in
                Button(list.title) {
                    AnyListExport.chosenList = list
                    dismiss()
                    onChosen()
                }
            }
            .navigationTitle("AnyList's Reminders List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// The Mac Shopping tab's Manage Pantry sheet: Usually Have, then Always on the List.
struct PantrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let learned = model.pantry.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        NavigationStack {
            List {
                Section {
                    if learned.isEmpty {
                        Text("Nothing yet. Swipe an item and tap Have It to add it.").foregroundStyle(.secondary)
                    }
                    ForEach(learned, id: \.key) { Text($0.value) }
                        .onDelete { idx in idx.map { learned[$0].key }.forEach(model.removeFromPantry) }
                } header: {
                    Text("Usually Have")
                } footer: {
                    Text("Items you said you have are remembered as things you usually have, and stay off the list next time. Remove one to put it back on the list by default.")
                }
                if !model.always.isEmpty {
                    let always = model.always.sorted()
                    Section("Always on the List") {
                        ForEach(always, id: \.self) { Text(ShoppingList.capitalized($0)) }
                            .onDelete { idx in idx.map { always[$0] }.forEach(model.removeFromAlways) }
                    }
                }
            }
            .navigationTitle("Pantry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
        }
    }
}
