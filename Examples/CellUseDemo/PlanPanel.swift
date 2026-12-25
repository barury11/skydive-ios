import SwiftUI
import CellUse

/// One task per explicit approval. It never opens a live Skydive session.
struct PlanPanel: View {
    let model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("plan.welcomeShown") private var welcomed = false
    @State private var welcome = false
    @State private var account = PlanAccount()
    @State private var goal = ""
    @State private var limit = 0
    @State private var status = ""
    @State private var page: ApprovalPage?
    @State private var confirm = false
    @State private var setup = false
    @State private var task: Task<Void,Never>?
    @State private var timeout: Task<Void,Never>?
    @State private var watching = false
    @State private var preparing = false
    @FocusState private var focus: Bool

    private var running: Bool { watching && model.agentRun?.active == true }
    private var busy: Bool { task != nil || running || model.closing }
    private var clean: String { goal.trimmingCharacters(in:.whitespacesAndNewlines) }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        status = ""
        task = Task { @MainActor in
            defer { task = nil }
            do { try await action() }
            catch {
                if !Task.isCancelled { status = PlanService.message(error) }
            }
        }
    }

    private func login(_ id: String? = nil) {
        perform {
            try await account.login(existing:id)
            if !welcomed { welcome = true }
            try await account.listModels()
        }
    }

    private func start() {
        focus = false
        let text = clean
        guard !busy, !text.isEmpty, text.count <= 800, !account.selected.isEmpty else { return }
        watching = false
        preparing = true
        perform {
            defer { preparing = false }
            do {
                let access = try await account.access()
                try await model.restorePhone()
                try Task.checkCancellation()
                guard phase == .active else { throw CancellationError() }
                try model.armPlan(goal:text, model:account.selected, access:access, limit:limit)
                watching = true
                timeout?.cancel()
                timeout = Task { @MainActor in
                    do { try await Task.sleep(for:.seconds(30)) } catch { return }
                    if running, model.agentRun?.report.runner.status == .idle {
                        await model.stop()
                        status = "Nie otwarto aplikacji w ciągu 30 s. Uruchom zadanie ponownie."
                    }
                }
            } catch {
                if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
                if let connection = error as? GlideReconnectError {
                    switch connection {
                    case .pairing, .choose: status = "Najpierw skonfiguruj sterowanie iPhonem."
                    case .tunnel: status = "Sprawdź, czy w WireGuard działa profil Skydive."
                    case .portrait: status = "Trzymaj iPhone’a pionowo."
                    default: status = "Brak połączenia z telefonem. Sprawdź Wi-Fi, VPN i parowanie."
                    }
                } else { throw error }
            }
        }
    }

    private var accountSection: some View {
        Section {
            if let label = account.label {
                Label(label,systemImage:"person.crop.circle").privacySensitive()
                if !account.models.isEmpty {
                    Picker("Model", selection:$account.selected) {
                        ForEach(account.models) { item in Text(verbatim:item.display_name).tag(item.slug) }
                    }
                } else {
                    Button("Odśwież listę modeli") { perform { try await account.listModels() } }
                }
                HStack {
                    Text("Plan ChatGPT").font(.subheadline)
                    Spacer()
                    Link("Sprawdź użycie",destination:URL(string:"https://chatgpt.com/settings/usage")!)
                }
                Button("Test tekstowy bez zrzutu ekranu") {
                    perform {
                        watching = false
                        let access = try await account.access()
                        _ = try await PlanService.request(access:access,model:account.selected,
                            instructions:"Reply only with OK.",text:"Test",jpeg:nil)
                        status = "Model odpowiedział. Dostęp do planu działa dla tekstu."
                    }
                }.disabled(account.selected.isEmpty)
            } else {
                Text("Połącz plan przez OpenAI. To osobna zgoda, nawet jeśli korzystasz już ze Skydive.")
                Button("Continue with ChatGPT") { login() }
                    .buttonStyle(.borderedProminent).tint(.black)
            }
            if !account.saved.isEmpty {
                Menu("Konto i logowanie") {
                    ForEach(account.saved,id:\.id) { saved in
                        Button(saved.label) { login(saved.id) }
                    }
                    Button("Dodaj konto") { login() }
                    if account.signedIn {
                        Button("Wyloguj z trybu zadań",role:.destructive) {
                            perform {
                                watching = false
                                goal = ""
                                let revoked = try await account.logout()
                                status = revoked ? "Wylogowano." : "Wylogowano lokalnie. Sprawdź dostęp aplikacji w ustawieniach ChatGPT."
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Konto")
        } footer: {
            Text("Test i zadania korzystają z planu ChatGPT lub dostępnych kredytów zgodnie z Twoimi ustawieniami. Dostęp może zależeć od zgody administratora.")
        }
        .disabled(busy || !account.ready)
    }

    private var taskSection: some View {
        Section {
            TextField("Np. Ile wynosi wynik na ekranie?",text:$goal,axis:.vertical)
                .lineLimit(2...5).focused($focus).privacySensitive()
            Picker("Sterowanie", selection:$limit) {
                Text("Tylko odczyt").tag(0)
                Text("1 ruch").tag(1)
                Text("Do 3 ruchów").tag(3)
            }
            Button { focus = false; confirm = true } label: {
                Label("Rozpocznij zadanie",systemImage:"play.fill").frame(maxWidth:.infinity)
            }.buttonStyle(.borderedProminent)
                .disabled(clean.isEmpty || clean.count > 800 || account.selected.isEmpty)
            Button("Konfiguracja telefonu") { focus = false; setup = true }
        } header: {
            Text("Zadanie na iPhonie")
        } footer: {
            Text("Wpisz polecenie lub podyktuj je klawiaturą iOS. Gdy zobaczysz „Otwórz aplikację”, przełącz się do niej. Wróć tutaj, aby zatrzymać zadanie lub przeczytać odpowiedź. Maksymalnie 800 znaków.")
        }
        .disabled(busy)
    }

    @ViewBuilder private var progressSection: some View {
        if running {
            Section {
                Label("Otwórz aplikację",systemImage:"rectangle.on.rectangle")
                    .font(.headline)
                Text("Masz 30 s na przełączenie. Pierwszy zrzut po 4 s w tle. Obserwuj ekran i nie dotykaj go. Wróć tutaj, żeby zatrzymać zadanie.")
                Button("Zatrzymaj",role:.destructive) {
                    timeout?.cancel()
                    perform { await model.stop() }
                }
            }
        } else if task != nil {
            Section {
                HStack {
                    ProgressView()
                    Text(preparing ? "Łączę z iPhonem…" : "Łączę z OpenAI…")
                    Spacer()
                    Button("Anuluj") { task?.cancel() }
                }
            }
        }
        if !status.isEmpty {
            Section { Text(verbatim:status).foregroundStyle(.secondary) }
        }
        if watching, !running, let report = model.agentRun?.report.runner {
            Section("Ostatnie zadanie") {
                if !model.glideStatus.isEmpty {
                    Text(verbatim:model.glideStatus).textSelection(.enabled).privacySensitive()
                }
                LabeledContent("Wykonane ruchy",value:String(report.acceptedInputCount))
                if let reason = report.stopReason {
                    Text(stopText(reason)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func stopText(_ reason: String) -> String {
        switch reason {
        case "returnedToForeground": "Powrót do aplikacji zatrzymał zadanie."
        case "decisionTimedOut","runTimedOut","staleDecision": "Odpowiedź trwała za długo. Spróbuj szybszego modelu."
        case "stoppedByUser": "Zatrzymano."
        case "agentFailed": "Przerwano zadanie."
        default: "Zadanie przerwane (\(reason)). Sprawdź ekran."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                progressSection
                if account.signedIn { taskSection }
                accountSection
            }
            .navigationTitle("Plan ChatGPT")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("Gotowe") { dismiss() }.disabled(busy)
                }
            }
            .onAppear {
                guard !account.ready else { return }
                perform {
                    try account.load()
                    if account.signedIn { try await account.listModels() }
                }
            }
            .onChange(of:account.browserURL) { _,url in page = url.map { ApprovalPage(url:$0) } }
            .onChange(of:phase) { _,value in
                if value == .background {
                    timeout?.cancel()
                    if preparing { task?.cancel() }
                }
            }
            .sheet(item:$page,onDismiss:{
                if account.browserURL != nil { task?.cancel() }
            }) { page in ApprovalBrowser(url:page.url).ignoresSafeArea() }
            .sheet(isPresented:$setup) { NavigationStack { PhoneSetup(model:model) } }
            .alert("Korzystasz z planu ChatGPT",isPresented:$welcome) {
                Button("Rozumiem") { welcomed = true }
            } message: {
                Text("Użyciem planu i kredytów możesz zarządzać w ustawieniach ChatGPT.")
            }
            .alert("Udostępnić ekran OpenAI?",isPresented:$confirm) {
                Button(limit == 0 ? "Udostępnij zrzut" : "Udostępnij i zezwól na ruchy") { start() }
                Button("Anuluj",role:.cancel) {}
            } message: {
                Text("Polecenie i do \(max(1,limit)) pełnych zrzutów ekranu z powiadomieniami trafi do OpenAI. \(limit == 0 ? "Bez sterowania." : "Model może dotykać ekranu, przewijać i wpisywać tekst. Może się pomylić.") Nie otwieraj prywatnych danych, haseł ani płatności. Zadanie działa w tle do 25 s.")
            }
        }
        .interactiveDismissDisabled(busy)
    }
}
