import SwiftUI

/// Regulars (Figma 8d): pushed from the Shopping More menu. Collapsible category sections with
/// counts; tap a circle to put a regular on this week's list. The app remembers closed sections.
struct RegularsView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var adding = false
    @State private var scanning = false
    @AppStorage("regulars.collapsed") private var collapsedText = ""

    private var shown: [Regular] {
        search.isEmpty ? model.regulars : model.regulars.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
    private var collapsed: Set<String> { Set(collapsedText.split(separator: "|").map(String.init)) }

    var body: some View {
        List {
            ForEach(AppModel.regularCategories, id: \.self) { cat in
                let items = shown.filter { $0.category == cat }
                if !items.isEmpty {
                    Section(isExpanded: Binding(
                        get: { !search.isEmpty || !collapsed.contains(cat) },
                        set: { open in
                            var c = collapsed
                            if open { c.remove(cat) } else { c.insert(cat) }
                            collapsedText = c.sorted().joined(separator: "|")
                        })) {
                        ForEach(items) { r in
                            Button { model.setOnList(r, !r.onList) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: r.onList ? "checkmark.circle.fill" : "circle")
                                        .font(.title2)
                                        .foregroundStyle(r.onList ? Color.accentColor : Color.secondary)
                                    if let s = r.imageURL, let url = URL(string: s) {
                                        AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                                            .frame(width: 36, height: 36)
                                            .accessibilityHidden(true)
                                    }
                                    Text(r.title).foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(r.onList ? [.isButton, .isSelected] : .isButton)
                            .accessibilityValue(r.onList ? "on this week's list" : "not on the list")
                        }
                        .onDelete { idx in idx.map { items[$0] }.forEach(model.deleteRegular) }
                    } header: {
                        Text("\(cat) · \(items.count)")
                    }
                }
            }
            if model.loaded && model.regulars.isEmpty {
                ContentUnavailableView("No regulars yet", systemImage: "basket",
                                       description: Text("Add the things you buy most weeks, then check what you need."))
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Regulars")
        .searchable(text: $search, prompt: "Search regulars")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Scan a Pantry Item", systemImage: "barcode.viewfinder") { scanning = true }
                    .accessibilityInputLabels(["Scan", "Scan a Pantry Item"])
                Button("New Item", systemImage: "plus") { adding = true }
                    .accessibilityInputLabels(["Add", "New Item"])
            }
        }
        .sheet(isPresented: $adding) { AddItemSheet() }
        .sheet(isPresented: $scanning) { ScanSheet() }
    }
}
