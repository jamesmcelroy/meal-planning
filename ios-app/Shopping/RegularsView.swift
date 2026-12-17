import SwiftUI

struct RegularsView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var adding = false
    @State private var scanning = false

    private var shown: [Regular] {
        search.isEmpty ? model.regulars : model.regulars.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(AppModel.regularCategories, id: \.self) { cat in
                    let items = shown.filter { $0.category == cat }
                    if !items.isEmpty {
                        Section(cat) {
                            ForEach(items) { r in
                                Button { model.setOnList(r, !r.onList) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: r.onList ? "checkmark.circle.fill" : "circle")
                                            .font(.title2)
                                            .foregroundStyle(r.onList ? Color.accentColor : Color.secondary)
                                        if let s = r.imageURL, let url = URL(string: s) {
                                            AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                                                .frame(width: 36, height: 36)
                                        }
                                        Text(r.title).foregroundStyle(.primary)
                                    }
                                }
                                .accessibilityAddTraits(r.onList ? .isSelected : [])
                            }
                            .onDelete { idx in idx.map { items[$0] }.forEach(model.deleteRegular) }
                        }
                    }
                }
                if model.loaded && model.regulars.isEmpty {
                    ContentUnavailableView("No regulars yet", systemImage: "basket",
                                           description: Text("Add the things you buy most weeks, then check what you need."))
                }
            }
            .navigationTitle("Regulars")
            .searchable(text: $search, prompt: "Search regulars")
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Scan a Pantry Item", systemImage: "barcode.viewfinder") { scanning = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Item", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { AddItemSheet() }
            .sheet(isPresented: $scanning) { ScanSheet() }
        }
    }
}
