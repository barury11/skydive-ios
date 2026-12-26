import SwiftUI
import SafariServices
import UniformTypeIdentifiers
import AVFoundation
import Combine
import CellUse

struct ApprovalPage: Identifiable {
    let url: URL
    let id = UUID()
}

struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}

struct GlideHome: View {
    @State private var live = LiveSession()
    @State private var operation: Task<Void,Never>?
    @State private var page: ApprovalPage?
    @State private var confirm = false
    @State private var settings = false
    @State private var setup = false
    @State private var history = false
    @State private var preparing = false
    @State private var problem = ""
    @State private var success = ""
    @State private var goal = ""
    @State private var waitForApp = false
    @AppStorage("glide.connectedOnce") private var paired = false
    @AppStorage("plan.live.voice") private var microphone = true
    @AppStorage("plan.live.speak") private var speak = true
    @AppStorage("plan.live.language") private var language = "pl-PL"
    @AppStorage("plan.live.network") private var network = false
    @AppStorage("plan.live.hide") private var hidden = false
    @AppStorage("plan.live.island") private var island = true
    @AppStorage("plan.live.watch") private var watch = false
    // Keep an explicit read-only choice when upgrading from the old picker.
    @AppStorage("plan.live.autoControl") private var automatic = (UserDefaults.standard.object(forKey:"plan.live.limit") as? Int) != 0
    @AppStorage("plan.live.fastControl") private var fast = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var typing: Bool
    private var account: PlanAccount { live.account }
    private var busy: Bool { operation != nil || live.closing || live.phone.closing }
    private var ready: Bool { paired || live.phone.phoneReady }
    private var options: LiveOptions {
        LiveOptions(language:language,networkSpeech:network,voice:microphone,spoken:speak,hidden:hidden,observe:watch,control:automatic,fast:fast,island:island)
    }
    private var chosen: String {
        account.models.first(where:{ $0.slug == account.selected })?.display_name ?? "Wybierz model"
    }
    private var state: String {
        if preparing { return "Łączę z iPhonem…" }
        if live.paused { return "Pauza" }
        if live.processing { return "Pracuję…" }
        if live.speaking { return "Odpowiadam" }
        if live.active { return microphone ? "Słucham" : "Czekam na tekst" }
        if busy { return "Chwileczkę…" }
        if !account.signedIn { return "Porozmawiaj z iPhonem" }
        return ready ? "Co robimy?" : "Połącz iPhone’a"
    }
    private var primary: String {
        if operation != nil { return "Anuluj" }
        if live.active { return "Zakończ sesję" }
        if !account.ready { return "Spróbuj ponownie" }
        if !account.signedIn { return "Continue with ChatGPT" }
        if account.selected.isEmpty { return "Pobierz modele" }
        if !ready { return "Skonfiguruj telefon" }
        return "Rozpocznij sesję"
    }
    private var detail: String {
        if !problem.isEmpty { return problem }
        if !success.isEmpty { return success }
        if !live.transcript.isEmpty { return live.transcript }
        if !live.message.isEmpty { return live.message }
        if !account.signedIn { return "Połącz plan ChatGPT, żeby rozmawiać o tym, co widzisz na ekranie." }
        if !ready { return "Włącz Wi-Fi i skonfiguruj lokalny tunel oraz sterowanie telefonem." }
        return microphone ? "Gdy usłyszysz odpowiedź, możesz zadać kolejne pytanie w tej samej sesji." : "Pisz do asystenta lub przełącz się do aplikacji, którą ma zobaczyć."
    }

    private func perform(_ body: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        problem = ""
        success = ""
        operation = Task { @MainActor in
            defer { operation = nil; preparing = false }
            do { try await body() }
            catch {
                guard !Task.isCancelled else { return }
                if let connection = error as? GlideReconnectError {
                    switch connection {
                    case .pairing, .choose: problem = "Sprawdź parowanie w konfiguracji telefonu."; setup = true
                    case .portrait: problem = "Ustaw iPhone’a pionowo."
                    case .tunnel: problem = "Włącz profil Skydive w WireGuard."
                    default: problem = "Sprawdź Wi-Fi, WireGuard i parowanie telefonu."
                    }
                } else if preparing && !(error is PlanStream.Failure) && !(error is URLError) {
                    problem = error.localizedDescription
                } else { problem = PlanService.message(error) }
            }
        }
    }

    private func load() {
        perform {
            try account.load()
            if account.signedIn { try await account.listModels() }
        }
    }
    private func login(_ id: String? = nil) {
        perform {
            try await account.login(existing:id)
            live.clearHistory()
            try await account.listModels()
        }
    }
    private func mainAction() {
        if let operation { operation.cancel() }
        else if live.active { live.stop() }
        else if !account.ready { load() }
        else if !account.signedIn { login() }
        else if account.selected.isEmpty { perform { try await account.listModels() } }
        else if !ready { setup = true }
        else {
            live.startup.begin(.prompt)
            confirm = true
        }
    }
    private func shortcut() {
        guard phase == .active, !busy, !settings, !setup, !history, !live.active, page == nil,
              SkydiveLaunch.shared.consume() else { return }
        mainAction()
    }

    var body: some View {
        surface
            .sheet(isPresented:$setup) { NavigationStack { PhoneSetup(model:live.phone) }.preferredColorScheme(.light) }
            .sheet(isPresented:$settings) { preferences }
            .sheet(isPresented:$history) { conversation }
            .sheet(item:$page,onDismiss:{
                if account.browserURL != nil { operation?.cancel() }
            }) { page in ApprovalBrowser(url:page.url).ignoresSafeArea() }
            .alert("Rozpocząć sesję?",isPresented:$confirm) {
                Button("Rozpocznij") {
                    live.startup.mark(.confirmed)
                    preparing = true
                    perform { try await live.begin(options) }
                }
                Button("Anuluj",role:.cancel) { live.startup.mark(.cancelled) }
            } message: { Text(consent) }
            .onAppear { if !account.ready { load() } }
            .onChange(of:account.browserURL) { _,url in page = url.map { ApprovalPage(url:$0) } }
            .onChange(of:phase) { _,next in
                if next == .background {
                    if preparing { operation?.cancel() }
                    live.scene(background:true)
                } else if next == .inactive {
                    live.returning()
                } else if next == .active {
                    live.scene(background:false)
                    shortcut()
                }
            }
            .onChange(of:SkydiveLaunch.shared.pending) { _,_ in shortcut() }
            .onChange(of:busy) { _,value in if !value { shortcut() } }
            .onChange(of:live.active) { _,value in
                if value { live.startup.mark(.viewReady) }
                else { goal = ""; typing = false }
            }
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)
                .receive(on:DispatchQueue.main)) { _ in
                if live.active || preparing { live.startup.mark(.memory) }
            }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.mediaServicesWereResetNotification)
                .receive(on:DispatchQueue.main)) { _ in
                guard live.recording else { return }
                live.startup.mark(.reset)
                live.stop("iOS zresetował dźwięk. Rozpocznij nową sesję.")
            }
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                if preparing { operation?.cancel() }
                live.stop("Telefon zablokowany. Sesja zakończona.")
            }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)
                .receive(on:DispatchQueue.main)) { info in
                if (info.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                    live.pause("Przerwano dźwięk. Wznów sesję, kiedy będziesz gotowy.")
                }
            }
            .preferredColorScheme(.light)
    }

    private var consent: String {
        let voice = !microphone ? "Mikrofon wyłączony." : network
            ? "Mikrofon działa również w tle. Apple może przetwarzać mowę, gdy lokalna transkrypcja jest niedostępna."
            : "Mikrofon działa również w tle. Mowę rozpoznaje iPhone."
        let controls = automatic ? "W trybie Auto AI może dotykać ekranu, przewijać i wpisywać tekst na Twoje polecenie. Obserwuj ekran. Użyj „Przerwij”, żeby zatrzymać zadanie." : "Tylko odczyt. Bez gestów."
        let watching = watch ? " „Obserwuj” pozwala wysłać do 5 obrazów na polecenie." : ""
        return "\(voice) OpenAI otrzyma polecenia, krótki kontekst i wybrane pełne zrzuty innych aplikacji z powiadomieniami. \(controls)\(watching) Unikaj haseł i płatności. Zużywasz plan ChatGPT lub kredyty zgodnie z ustawieniami."
    }

    private var surface: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing:18) {
                    header
                    Spacer(minLength:0)
                    if !typing {
                        SkydiveBloom(size:min(156,geo.size.width*0.39,geo.size.height*0.19),
                            listening:live.recording,visible:!settings && !setup && !history && page == nil)
                            .scaleEffect(live.recording && !reduced ? 1.05 : 1)
                            .animation(reduced ? nil : .spring(duration:0.4),value:live.recording)
                    }
                    VStack(spacing:9) {
                        Text(state).font(.title.bold()).tracking(-0.7)
                        Text(verbatim:detail).font(.body).foregroundStyle(problem.isEmpty ? Color.secondary : Color.red)
                            .lineLimit(5).privacySensitive().textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        if let stage = live.interruptedStage {
                            VStack(spacing:6) {
                                Label("Poprzednia sesja została przerwana",systemImage:"exclamationmark.triangle")
                                    .font(.subheadline.bold()).foregroundStyle(.orange)
                                Text("Ostatni etap · \(stage)").font(.subheadline).textSelection(.enabled)
                                Text("Dziennik jest w ustawieniach. Zapisz go przed kolejną próbą.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                ShareLink(item:live.startup.report) { Label("Udostępnij dziennik",systemImage:"square.and.arrow.up") }
                                Button("Ukryj") { live.dismissInterrupted() }.font(.footnote)
                            }.padding(12).background(.white,in:RoundedRectangle(cornerRadius:16))
                        }
                        if !live.active && !busy && account.signedIn {
                            modelPicker
                            Picker("Sterowanie",selection:$automatic) {
                                Text("Auto").tag(true)
                                Text("Tylko odczyt").tag(false)
                            }.pickerStyle(.segmented).padding(.top,5)
                            Text(automatic ? "AI dobierze kroki. Użyj „Przerwij”, żeby je zatrzymać." : "AI widzi ekran i odpowiada bez dotykania.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.multilineTextAlignment(.center)
                    if live.active { controls }
                    Spacer(minLength:0)
                    Button(action:mainAction) {
                        Label(primary,systemImage:live.active ? "stop.fill" : operation != nil ? "xmark" : microphone ? "waveform" : "keyboard")
                            .font(.headline).frame(maxWidth:.infinity,minHeight:57)
                            .foregroundStyle(.white).background((live.active ? Color.red : Color.blue).gradient,in:Capsule())
                    }.buttonStyle(.plain).disabled(live.closing || live.phone.closing)
                    if !live.active {
                        Text("Plan ChatGPT  ·  \(microphone ? (language == "pl-PL" ? "Polski" : "English") : "Tekst")")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                }.padding(.horizontal,22).padding(.vertical,16)
                    .frame(maxWidth:510,minHeight:geo.size.height)
                    .frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
        }.background(LinearGradient(colors:[.white,Color(red:0.91,green:0.95,blue:1)],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            Button { history = true } label: { Image(systemName:"bubble.left.and.text.bubble.right").frame(width:44,height:44) }
                .accessibilityLabel("Rozmowa").disabled(busy)
            Spacer()
            Image("SkydiveMark").resizable().frame(width:23,height:23)
            Text("Skydive").font(.title2.bold())
            Spacer()
            Button { settings = true } label: { Image(systemName:"gearshape").frame(width:44,height:44) }
                .accessibilityLabel("Ustawienia").disabled(live.active || busy)
        }.font(.title3)
    }

    private var modelPicker: some View {
        @Bindable var owner = account
        return Picker("Model",selection:$owner.selected) {
            ForEach(owner.models) { item in Text(verbatim:item.display_name).tag(item.slug) }
        }.pickerStyle(.menu).disabled(owner.models.isEmpty)
    }

    private var controls: some View {
        VStack(spacing:12) {
            Text("\(chosen) · \(live.mode)").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(live.paused ? "Wznów" : "Pauza") {
                    if live.paused { live.resume() } else { live.pause() }
                }
                if live.processing || live.speaking { Button("Przerwij") { live.cancel() } }
            }.buttonStyle(.bordered)
            if live.sharing {
                HStack(alignment:.bottom) {
                    TextField("Wpisz polecenie…",text:$goal,axis:.vertical)
                        .focused($typing).lineLimit(1...4).privacySensitive().padding(.vertical,10)
                    Button {
                        typing = false
                        live.submit(goal,waitForSwitch:waitForApp || !microphone)
                        goal = ""
                    } label: {
                        Image(systemName:"arrow.up.circle.fill").font(.largeTitle).padding(.bottom,3)
                    }.disabled(goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || goal.count > 800)
                        .accessibilityLabel("Wyślij")
                }.padding(.horizontal,13).background(.white,in:RoundedRectangle(cornerRadius:21))
                if microphone {
                    Toggle("Zaczekaj na przełączenie po wpisaniu",isOn:$waitForApp).font(.footnote)
                } else {
                    Text("Po wysłaniu przejdź do aplikacji w ciągu 15 sekund. iOS może ograniczyć czas w tle.").font(.footnote)
                }
                if live.recording { Text(live.localSpeech ? "Mowa na urządzeniu" : "Rozpoznawanie przez Apple").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Dziennik sesji") { SessionReport(log:live.startup) }
                    NavigationLink("Test głosu bez obrazu") {
                        SpeechCheck(log:live.startup,language:language,network:network)
                    }
                } header: { Text("Diagnostyka") } footer: {
                    Text("Build \(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?") · Dziennik pozostaje na telefonie do kolejnej próby lub usunięcia.")
                }
                Section("Konto") {
                    if let label = account.label {
                        Text(verbatim:label).privacySensitive()
                        modelPicker
                        Button("Odśwież modele") {
                            settings = false
                            perform { try await account.listModels() }
                        }
                        Button("Test tekstowy z planu") {
                            settings = false
                            perform {
                                let key = try await account.access()
                                _ = try await PlanService.request(access:key,model:account.selected,
                                    instructions:"Reply only with OK.",text:"Test",jpeg:nil)
                                success = "Model odpowiedział na test tekstowy."
                            }
                        }.disabled(account.selected.isEmpty)
                        Button("Wyloguj",role:.destructive) {
                            settings = false
                            goal = ""
                            live.clearHistory()
                            perform {
                                let revoked = try await account.logout(); if !revoked { problem = "Wylogowano lokalnie. Sprawdź dostęp w ChatGPT." }
                            }
                        }
                    }
                    ForEach(account.saved,id:\.id) { saved in
                        Button("Zaloguj ponownie · \(saved.label)") { settings = false; login(saved.id) }.privacySensitive()
                    }
                    Button("Continue with ChatGPT") { settings = false; login() }
                    Link("Użycie i kredyty",destination:URL(string:"https://chatgpt.com/settings/usage")!)
                }
                Section {
                    Toggle("Mikrofon",isOn:$microphone)
                    if microphone {
                        Picker("Język",selection:$language) {
                            Text("Polski").tag("pl-PL")
                            Text("English").tag("en-US")
                        }
                        Toggle("Czytaj odpowiedzi",isOn:$speak)
                        Toggle("Zezwól na rozpoznawanie przez Apple w sieci",isOn:$network)
                    }
                } header: { Text("Rozmowa") } footer: {
                    Text("Jeśli język jest dostępny lokalnie, mowa pozostaje na iPhonie. W czasie czytania mikrofon nie przyjmuje poleceń. Użyj przycisku Przerwij, aby mówić dalej.")
                }
                Section {
                    Toggle("Szybsze sterowanie",isOn:$fast)
                } header: { Text("Auto") } footer: {
                    Text("W trybie Auto wysyła mniejsze obrazy i ogranicza czas namysłu w obsługiwanych modelach. Wyłącz, jeśli AI pomija szczegóły. Tryb Tylko odczyt zachowuje pełną jakość.")
                }
                Section {
                    Toggle("Live Activity",isOn:$island)
                    if island { Toggle("Ukryj odpowiedzi w Live Activity",isOn:$hidden) }
                    Toggle("Włącz polecenie „Obserwuj”",isOn:$watch)
                } header: { Text("Ekran") } footer: {
                    Text("Powiedz np. „Obserwuj, kiedy skończy się pobieranie”. Przez 30 s aplikacja szuka zmian i wysyła do 5 obrazów. Bez gestów. Każde zapytanie może zużywać plan lub kredyty.")
                }
                Section("Telefon") {
                    NavigationLink("Konfiguracja telefonu") { PhoneSetup(model:live.phone) }
                    NavigationLink("Test mikrofonu") { MicrophoneCheck() }
                }
            }.navigationTitle("Ustawienia")
                .toolbar { Button("Gotowe") { settings = false } }
        }
    }

    private var conversation: some View {
        NavigationStack {
            List {
                NavigationLink("Dziennik sesji") { SessionReport(log:live.startup) }
                Section("Ostatnia sesja") {
                    LabeledContent("Zapytania",value:String(live.requests))
                    LabeledContent("Klatki sprawdzone lokalnie",value:String(live.observedFrames))
                    LabeledContent("Przesłane obrazy",value:String(live.images))
                    LabeledContent("Wykonane ruchy",value:String(live.actions))
                    LabeledContent("Ponowne oceny ekranu",value:String(live.rechecks))
                    if live.preparationMS > 0 { LabeledContent("Przygotowanie obrazu",value:"\(live.preparationMS) ms") }
                    if live.responseMS > 0 { LabeledContent("Ostatnia odpowiedź modelu",value:"\(live.responseMS) ms") }
                }
                Section {
                    ForEach(live.lines.reversed()) { item in
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.user ? "Ty" : "Asystent").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text(verbatim:item.text).textSelection(.enabled).privacySensitive()
                        }
                    }
                    if !live.lines.isEmpty {
                        Button("Wyczyść rozmowę",role:.destructive) { live.clearHistory() }.disabled(live.active)
                    }
                } header: { Text("Rozmowa") } footer: {
                    Text("Ostatnie 40 wpisów pozostaje w pamięci aplikacji do kolejnej sesji. Zrzuty i nagrania nie trafiają do historii.")
                }
                if live.active { Button("Zakończ sesję",role:.destructive) { live.stop() } }
            }.navigationTitle("Rozmowa")
                .toolbar { Button("Gotowe") { history = false } }
        }
    }
}
