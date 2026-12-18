import SwiftUI
import Vision
import VisionKit

/// Manage Pantry (Figma 8i): what the family keeps on hand, grouped by the shelves in the house,
/// with search, a camera check of each shelf, and Always on the List. Shared with the Mac app.
struct PantrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var naming = false
    @State private var newShelf = ""
    @State private var checking: String?
    @AppStorage("pantry.collapsed") private var collapsedText = "Always on the List"

    private var collapsed: Set<String> { Set(collapsedText.split(separator: "|").map(String.init)) }
    private func expanded(_ name: String) -> Binding<Bool> {
        Binding(get: { !search.isEmpty || !collapsed.contains(name) }, set: { open in
            var c = collapsed
            if open { c.remove(name) } else { c.insert(name) }
            collapsedText = c.sorted().joined(separator: "|")
        })
    }
    private func matches(_ name: String) -> Bool { search.isEmpty || name.localizedCaseInsensitiveContains(search) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.shelves, id: \.self) { shelf in
                    let items = model.items(onShelf: shelf).filter { matches($0.name) }
                    Section(isExpanded: expanded(shelf)) {
                        ForEach(items, id: \.key) { item in row(item) }
                            .onDelete { idx in idx.map { items[$0].key }.forEach(remove) }
                        if search.isEmpty {
                            Button("Check This Shelf with the Camera", systemImage: "camera") { checking = shelf }
                                .accessibilityLabel("Check \(shelf) with the camera")
                                .accessibilityInputLabels(["Check This Shelf", "Check \(shelf)"])
                        }
                    } header: {
                        Text("\(shelf) · \(model.items(onShelf: shelf).count)")
                    }
                }
                let loose = model.items(onShelf: nil).filter { matches($0.name) && !model.always.contains($0.key) }
                if !loose.isEmpty {
                    Section(isExpanded: expanded("Not on a shelf yet")) {
                        ForEach(loose, id: \.key) { item in row(item) }
                            .onDelete { idx in idx.map { loose[$0].key }.forEach(remove) }
                    } header: {
                        Text("Not on a shelf yet · \(loose.count)")
                    }
                }
                let always = model.always.sorted().filter { matches($0) }
                if !always.isEmpty {
                    Section(isExpanded: expanded("Always on the List")) {
                        ForEach(always, id: \.self) { Text(ShoppingList.capitalized($0)) }
                            .onDelete { idx in idx.map { always[$0] }.forEach(model.removeFromAlways) }
                    } header: {
                        Text("Always on the List · \(always.count)")
                    }
                }
                if search.isEmpty {
                    Section {
                        Button("Add a Shelf…", systemImage: "plus") { newShelf = ""; naming = true }
                        Menu("Delete a Shelf…", systemImage: "trash") {
                            ForEach(model.shelves, id: \.self) { s in
                                Button(s, role: .destructive) { model.deleteShelf(s) }
                            }
                        }
                    } footer: {
                        Text("Items you said you have are remembered and stay off the list. Touch and hold an item to move it to another shelf. Swipe to remove one, so it goes on the list again by default.")
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, prompt: "Search \(model.pantryItems.count) pantry items")
            .navigationTitle("Pantry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Add a Shelf", isPresented: $naming) {
                TextField("Shelf name, like Spice cabinet", text: $newShelf)
                Button("Cancel", role: .cancel) {}
                Button("Add") { model.addShelf(newShelf) }
            }
            .sheet(item: Binding(get: { checking.map(ShelfTarget.init) }, set: { checking = $0?.name })) { t in
                ShelfCheckSheet(shelf: t.name)
            }
        }
    }

    private func row(_ item: (key: String, name: String)) -> some View {
        Text(item.name)
            .contextMenu {
                Menu("Move to Shelf") {
                    ForEach(model.shelves, id: \.self) { s in
                        Button(s) { model.move(item.key, toShelf: s) }.disabled(model.shelfOf[item.key] == s)
                    }
                }
            }
            .accessibilityActions {
                ForEach(model.shelves, id: \.self) { s in
                    if model.shelfOf[item.key] != s { Button("Move to \(s)") { model.move(item.key, toShelf: s) } }
                }
            }
    }

    private func remove(_ key: String) {
        if model.pantry[key] != nil { model.removeFromPantry(key) } else { model.removeFromAlways(key) }
    }
}

struct ShelfTarget: Identifiable { let name: String; var id: String { name } }

/// Shelf check (Figma 8k): photograph a shelf; the labels are read on this iPhone (Apple Vision)
/// and the shelf's usual items the camera didn't spot are offered for the list, pre-selected.
struct ShelfCheckSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let shelf: String
    @State private var photographing = true
    @State private var image: UIImage?
    @State private var reading = false
    @State private var seen: [(key: String, name: String)] = []
    @State private var missing: [(key: String, name: String)] = []
    @State private var selected: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                if let image {
                    Section {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(reading ? "Photo of \(shelf)" : "Photo of \(shelf). Saw \(seen.count) items, didn't see \(missing.count).")
                    }
                }
                if reading {
                    Section { HStack { ProgressView(); Text("Reading the labels…") } }
                } else if image != nil {
                    Section {
                        ForEach(missing, id: \.key) { item in
                            CheckRow(checked: selected.contains(item.key), title: item.name, subtitle: nil) {
                                selected.formSymmetricDifference([item.key])
                            }
                        }
                        if missing.isEmpty { Text("The camera spotted everything usually on this shelf.").foregroundStyle(.secondary) }
                    } header: {
                        Text("Didn't See These")
                    } footer: {
                        Text("Based on the labels the camera could read. Items behind others or with small labels can be missed, so check before adding.")
                    }
                    if !seen.isEmpty {
                        Section("Saw These · \(seen.count)") {
                            ForEach(seen, id: \.key) { Text($0.name).foregroundStyle(.secondary) }
                        }
                    }
                    Section {
                        Button { model.addFromPantry(Array(selected)); dismiss() } label: {
                            Text("Add \(selected.count) to the List").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(selected.isEmpty)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    Section { Button("Take Another Photo", systemImage: "camera") { photographing = true } }
                }
            }
            .navigationTitle(shelf)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fullScreenCover(isPresented: $photographing) {
                CameraPicker { img in Task { await check(img) } }.ignoresSafeArea()
            }
        }
    }

    private func check(_ img: UIImage) async {
        image = img; reading = true
        let lines = await ProductLookup.readPhoto(img).labelLines.map { $0.lowercased() }
        let text = " " + lines.joined(separator: " ") + " "
        let items = model.items(onShelf: shelf)
        // An item counts as seen when every main word of its name shows up on a label.
        seen = items.filter { item in
            let words = item.name.lowercased().split(separator: " ").map(String.init).filter { $0.count >= 3 }
            return !words.isEmpty && words.allSatisfy { w in text.contains(w) || text.contains(String(w.dropLast())) }
        }
        let seenKeys = Set(seen.map(\.key))
        missing = items.filter { !seenKeys.contains($0.key) }
        selected = Set(missing.map(\.key))
        reading = false
        AccessibilityNotification.Announcement("Saw \(seen.count). Didn't see \(missing.count).").post()
    }
}

/// Reads an aisle sign live with the camera (VisionKit's text scanner), or from a photo where
/// live scanning isn't available. Tap the sign's text to use it.
struct SignScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onResult: (SignReader.Result) -> Void
    @State private var photographing = false

    var body: some View {
        NavigationStack {
            Group {
                if LiveTextScanner.isAvailable && !photographing {
                    LiveTextScanner { lines in onResult(SignReader.parse(lines)); dismiss() }
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .bottom) {
                            Text("Point the camera at the aisle sign, then tap the sign's words.")
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                                .padding()
                        }
                } else {
                    CameraPicker { image in
                        Task { onResult(await SignReader.read(image)); dismiss() }
                    }
                    .ignoresSafeArea()
                }
            }
            .navigationTitle("Scan the Aisle Sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct LiveTextScanner: UIViewControllerRepresentable {
    var onTap: ([(text: String, height: CGFloat)]) -> Void
    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.text()], qualityLevel: .accurate, recognizesMultipleItems: true,
                                           isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning { try? vc.startScanning() }
    }
    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) { vc.stopScanning() }
    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onTap: ([(text: String, height: CGFloat)]) -> Void
        private var current: [RecognizedItem] = []
        init(onTap: @escaping ([(text: String, height: CGFloat)]) -> Void) { self.onTap = onTap }
        func dataScanner(_ s: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) { current = allItems }
        func dataScanner(_ s: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) { current = allItems }
        func dataScanner(_ s: DataScannerViewController, didRemove removed: [RecognizedItem], allItems: [RecognizedItem]) { current = allItems }
        /// Uses everything the camera can read at that moment, so the number and the name both count.
        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            let lines: [(text: String, height: CGFloat)] = (current.isEmpty ? [item] : current).compactMap { r in
                guard case .text(let t) = r else { return nil }
                return (t.transcript, abs(r.bounds.bottomLeft.y - r.bounds.topLeft.y))
            }
            scanner.stopScanning()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onTap(lines)
        }
    }
}
