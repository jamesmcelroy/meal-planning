import SwiftUI

@main
struct ShoppingApp: App {
    @State private var model: AppModel
    @State private var planner: PlannerModel
    @State private var calendars = CalendarService()
    init() {
        let m = AppModel()
        _model = State(initialValue: m)
        _planner = State(initialValue: PlannerModel(auth: m.auth))
    }
    var body: some Scene {
        WindowGroup { RootView().environment(model).environment(planner).environment(calendars) }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlannerModel.self) private var planner
    @Environment(CalendarService.self) private var calendars
    @Environment(\.scenePhase) private var phase
    @SceneStorage("tab") private var tab = "plan"

    var body: some View {
        Group {
            if model.signedIn {
                TabView(selection: $tab) {
                    MealPlanView().tabItem { Label("Meal Plan", systemImage: "calendar") }.tag("plan")
                    VoteView().tabItem { Label("Vote", systemImage: "hand.thumbsup") }.tag("vote")
                    RecipesView().tabItem { Label("Recipes", systemImage: "book") }.tag("recipes")
                    ListView().tabItem { Label("Shopping", systemImage: "cart") }.tag("shopping")
                }
                .sheet(isPresented: Binding(get: { planner.currentUser == nil && !planner.members.isEmpty }, set: { _ in })) {
                    NamePickerView()
                }
            } else {
                SignInView()
            }
        }
        .task { await model.start() }
        .task(id: model.signedIn) { if model.signedIn { await planner.start() } }
        // While the app is open: keep the list in step with the family and watch which store you're in.
        .task(id: phase) {
            guard phase == .active else { model.location.stop(); return }
            model.location.start()
            calendars.reload()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if model.signedIn {
                    await model.refresh()
                    await planner.refresh()
                }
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
                } header: {
                    // App name as a wrapping heading; as a large navigation title it was cut off.
                    Text("McElroy Family Dinners")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                } footer: {
                    Text("The same password as McElroy Family Dinners on the Mac and the website.")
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
            .navigationTitle("Sign In")
        }
    }

    private func signIn() {
        guard !password.isEmpty else { return }
        busy = true
        Task { await model.signIn(password: password); busy = false }
    }
}
