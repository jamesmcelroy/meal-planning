import SwiftUI
import CoreLocation

/// Stores (Figma 8h): pushed from the Shopping More menu. Sign Out lives in the person menu.
struct StoresView: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var newName = ""
    @State private var toDelete: Store?

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Picker("Shopping at", selection: $model.chosenStoreID) {
                    Text("Automatic").tag(String?.none)
                    ForEach(model.stores) { s in Text(s.name).tag(Optional(s.id)) }
                }
            } footer: {
                Text("Automatic uses your location while the app is open to tell which store you're in.")
            }
            Section {
                ForEach(model.stores) { s in
                    AdaptiveStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            Text("\(model.aisles[s.id]?.items.count ?? 0) items mapped")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if model.nearbyStore?.id == s.id {
                            Label("Here", systemImage: "location.fill").foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { toDelete = s } }
                    .accessibilityActions { Button("Delete") { toDelete = s } }
                }
                Button("Add the Store I'm In", systemImage: "plus") { newName = ""; naming = true }
                    .disabled(model.location.current == nil)
            }
            if model.location.status == .denied || model.location.status == .restricted {
                Section {
                    Link("Allow Location in Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                } footer: {
                    Text("Without location, pick your store above.")
                }
            }
        }
        .navigationTitle("Stores")
        .alert("Name this store", isPresented: $naming) {
            TextField("Store name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                if let here = model.location.current, !newName.isEmpty { model.addStore(name: newName, at: here) }
            }
        }
        .confirmationDialog("Delete \(toDelete?.name ?? "")?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Store", role: .destructive) {
                if let s = toDelete { model.deleteStore(s) }
            }
        } message: {
            Text("Its aisle map is kept, in case you add it again.")
        }
    }
}
