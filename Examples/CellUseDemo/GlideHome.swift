import SwiftUI
import AVFoundation
import Combine
import CellUse

struct GlideHome: View {
    @State private var live = LiveSession()
    @State private var operation: Task<Void,Never>?
    @State private var question = ""
    @State private var confirmRemove = false
    @State private var confirm = false
    @State private var settings = false
    @State private var setup = false
    @State private var history = false
    @State private var preparing = false
    @State private var problem = ""
    @State private var goal = ""
    @State private var waitForApp = false
    @AppStorage("glide.connectedOnce") private var paired = false
    @AppStorage("local.voice") private var microphone = true
    @AppStorage("local.speak") private var speak = true
    private let language = "pl-PL"
    @AppStorage("local.hide") private var hidden = true
    @AppStorage("local.island") private var island = true
    @AppStorage("local.control") private var automatic = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var typing: Bool
    private var busy: Bool { operation != nil || live.model.busy || live.closing || live.phone.closing }
    private var ready: Bool { paired || live.phone.phoneReady }
    private var options: LiveOptions {
        LiveOptions(language:language,voice:microphone,spoken:speak,hidden:hidden,control:automatic,useModel:live.model.installed,island:island)
    }
    private var chosen: String {
        live.model.installed ? "Qwen3 0.6B" : "Polecenia lokalne"
    }
    private var state: String {
        if preparing { return "Łączę z iPhonem…" }
        if live.paused { return "Pauza" }
        if live.processing { return "Pracuję…" }
        if live.speaking { return "Odpowiadam" }
        if live.active { return microphone ? "Słucham" : "Czekam na tekst" }
        if busy { return "Chwileczkę…" }
        return ready ? "Co robimy?" : "Połącz iPhone’a"
    }
    private var primary: String {
        if operation != nil { return "Anuluj" }
        if live.active { return "Zakończ sesję" }
        if live.model.busy { return "Pokaż postęp" }
        if !ready { return "Skonfiguruj telefon" }
        return "Rozpocznij sesję"
    }
    private var detail: String {
        if !problem.isEmpty { return problem }
        if !live.transcript.isEmpty { return live.transcript }
        if !live.message.isEmpty { return live.message }
        if live.model.busy { return live.model.status }
        if !ready { return "Włącz Wi-Fi i skonfiguruj lokalny tunel oraz sterowanie telefonem." }
        return microphone ? "Gdy usłyszysz odpowiedź, możesz zadać kolejne pytanie w tej samej sesji." : "Pisz do asystenta lub przełącz się do aplikacji, którą ma zobaczyć."
    }

    private func perform(_ body: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        problem = ""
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
                } else { problem = error.localizedDescription }
            }
        }
    }
    private func mainAction() {
        if let operation { operation.cancel() }
        else if live.active { live.stop() }
        else if live.model.busy { settings = true }
        else if !ready { setup = true }
        else {
            live.startup.begin(.prompt)
            confirm = true
        }
    }
    private func shortcut() {
        guard phase == .active, !busy, !settings, !setup, !history, !live.active,
              SkydiveLaunch.shared.consume() else { return }
        mainAction()
    }

    var body: some View {
        surface
            .sheet(isPresented:$setup) { NavigationStack { PhoneSetup(model:live.phone) }.preferredColorScheme(.light) }
            .sheet(isPresented:$settings) { preferences }
            .sheet(isPresented:$history) { conversation }
            .alert("Rozpocząć sesję?",isPresented:$confirm) {
                Button("Rozpocznij") {
                    live.startup.mark(.confirmed)
                    preparing = true
                    perform { try await live.begin(options) }
                }
                Button("Anuluj",role:.cancel) { live.startup.mark(.cancelled) }
            } message: { Text(consent) }
            .onAppear { shortcut() }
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
                live.memoryWarning()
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
        let voice = microphone ? "iPhone rozpoznaje mowę lokalnie, także w tle." : "Mikrofon jest wyłączony."
        let controls = automatic ? "Na Twoje polecenie aplikacja może otwierać aplikacje, stukać i przewijać. Obserwuj ekran. Przerwij zadanie przyciskiem lub powiedz „anuluj”." : "Tylko odczyt, bez gestów."
        return "\(voice) Ekran jest odczytywany na tym urządzeniu. \(controls) Nie używaj przy hasłach i płatnościach."
    }

    private var surface: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing:18) {
                    header
                    Spacer(minLength:0)
                    if !typing {
                        SkydiveBloom(size:min(156,geo.size.width*0.39,geo.size.height*0.19),
                            listening:live.recording,visible:!settings && !setup && !history)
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
                        if !live.active && !busy {
                            Button { settings = true } label: {
                                Label(live.model.installed ? "Qwen3 0.6B · Na iPhonie" : "Pobierz model · 639 MB",
                                      systemImage:live.model.installed ? "cpu" : "arrow.down.circle")
                            }.buttonStyle(.bordered)
                            Picker("Polecenia",selection:$microphone) {
                                Text("Mowa i tekst").tag(true)
                                Text("Tylko tekst").tag(false)
                            }.pickerStyle(.segmented)
                            Picker("Sterowanie",selection:$automatic) {
                                Text("Sterowanie").tag(true)
                                Text("Tylko odczyt").tag(false)
                            }.pickerStyle(.segmented).padding(.top,5)
                            Text(automatic ? "Powiedz „Otwórz Zegar, a potem kliknij Alarm”." : "AI widzi ekran i odpowiada bez dotykania.")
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
                        Text("Na iPhonie  ·  \(microphone ? (language == "pl-PL" ? "Polski" : "English") : "Tekst")")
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
            Text("Skydive Local").font(.headline.bold())
            Spacer()
            Button { settings = true } label: { Image(systemName:"gearshape").frame(width:44,height:44) }
                .accessibilityLabel("Ustawienia").disabled(live.active || busy)
        }.font(.title3)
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
                        live.submit(goal,waitForSwitch:waitForApp || (!microphone && LocalCommand.parse(goal).first.map { if case .ask = $0 { return false }; return true } == true))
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
                if live.recording { Text("Mowa na urządzeniu").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var modelControls: some View {
        Section {
            if live.model.busy {
                if live.model.megabytes > 0 && !live.model.installed {
                    ProgressView(value:min(639.0,Double(live.model.megabytes)),total:639)
                } else { ProgressView() }
                Button("Anuluj") { live.model.cancel() }
            } else if live.model.installed {
                Label("Qwen3 0.6B · Q8",systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                TextField("Zapytaj bez parowania telefonu",text:$question,axis:.vertical).lineLimit(1...4)
                Button("Sprawdź model") {
                    let text = question.trimmingCharacters(in:.whitespacesAndNewlines)
                    live.model.test(text.isEmpty ? "Ile to dwa plus dwa?" : String(text.prefix(500)))
                }
                Button("Usuń model",role:.destructive) { confirmRemove = true }
                    .confirmationDialog("Usunąć lokalny plik Qwen?",isPresented:$confirmRemove) {
                        Button("Usuń 639 MB",role:.destructive) { live.model.remove() }
                    }
            } else {
                Button("Pobierz Qwen3 0.6B · 639 MB",systemImage:"arrow.down.circle") { live.model.download() }
            }
            if !live.model.status.isEmpty { Text(verbatim:live.model.status).font(.callout).textSelection(.enabled).privacySensitive() }
        } header: { Text("Model na iPhonie") } footer: {
            Text("Jednorazowe pobranie z Hugging Face. Pozostaw aplikację otwartą. Qwen odpowiada na pytania i dobiera napisy po opisie. Proste gesty i odczyt napisów działają też bez niego.")
        }
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                modelControls
                Section("Głos") {
                    Toggle("Mikrofon",isOn:$microphone)
                    if microphone {
                        Toggle("Czytaj odpowiedzi",isOn:$speak)
                        NavigationLink("Sprawdź polską mowę offline") { SpeechCheck(log:live.startup,language:language) }
                        NavigationLink("Test mikrofonu") { MicrophoneCheck() }
                    }
                }
                Section("Telefon") {
                    NavigationLink("Parowanie i WireGuard") { PhoneSetup(model:live.phone) }
                    Toggle("Live Activity",isOn:$island)
                    if island { Toggle("Ukryj odpowiedzi na blokadzie",isOn:$hidden) }
                    NavigationLink("Dziennik sesji") { SessionReport(log:live.startup) }
                }
                Section {
                    Text("„Otwórz Zegar, a potem kliknij Alarm”")
                    Text("„Przewiń w dół” lub „Przeczytaj ekran”")
                    Text("„Wybierz opcję zmiany jasności”")
                    Text("„Anuluj” przerywa zadanie. „Stop” kończy sesję.")
                } header: { Text("Wypróbuj") } footer: {
                    Text("Model rozumie napisy, ale może się pomylić. Obserwuj ekran. Przy hasłach, zakupach i danych prywatnych zakończ sesję.")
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
                    LabeledContent("Wywołania Qwen",value:String(live.requests))
                    LabeledContent("Zauważone klatki",value:String(live.observedFrames))
                    LabeledContent("Lokalne odczyty napisów",value:String(live.images))
                    LabeledContent("Wykonane ruchy",value:String(live.actions))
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
