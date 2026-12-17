import SwiftUI

@main
struct ShoppingApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup { RootView().environment(model) }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if model.signedIn {
                TabView {
                    ListView().tabItem { Label("List", systemImage: "checklist") }
                    RegularsView().tabItem { Label("Regulars", systemImage: "basket") }
                    StoresView().tabItem { Label("Stores", systemImage: "storefront") }
                }
            } else {
                SignInView()
            }
        }
        .task { await model.start() }
        // While the app is open: keep the list in step with the family and watch which store you're in.
        .task(id: phase) {
            guard phase == .active else { model.location.stop(); return }
            model.location.start()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if model.signedIn { await model.refresh() }
            }
        }
    }
}

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Family password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                } footer: {
                    Text("The same password as McElroy Family Dinners.")
                }
                if let e = model.errorMessage {
                    Section { Text(e).foregroundStyle(.red) }
                }
                Section {
                    Button(action: signIn) {
                        if busy { ProgressView() } else { Text("Sign In") }
                    }
                    .disabled(password.isEmpty || busy)
                }
            }
            .navigationTitle("Shopping")
        }
    }

    private func signIn() {
        guard !password.isEmpty else { return }
        busy = true
        Task { await model.signIn(password: password); busy = false }
    }
}
