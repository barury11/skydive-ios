import Foundation
import Observation
import UIKit
import CellUse
import CellUseRuntime
import DeviceHubClient
import DeviceHubCore
import DeviceHubMedia

struct LiveOptions {
    let language: String
    let networkSpeech, voice, spoken, hidden, observe: Bool
    let control, fast: Bool
    var island = true
}

@MainActor @Observable final class LiveSession {
    struct Line: Identifiable {
        let id = UUID()
        let user: Bool
        let text: String
    }
    let phone = ProbeModel()
    let account = PlanAccount()
    private let activity = SessionActivity()
    let startup = SessionStartup()
    private(set) var showInterrupted = true
    var interruptedStage: String? { showInterrupted ? startup.interrupted?.rawValue : nil }
    private let voice = LiveVoice()
    private let launcher = PairedLauncher()
    private var options = LiveOptions(language:"pl-PL",networkSpeech:false,voice:true,spoken:true,hidden:false,observe:false,control:false,fast:true)
    private var selected = ""
    private var turn = LiveTurn()
    @ObservationIgnored private var work: Task<Void,Never>?
    @ObservationIgnored private var clearNote: Task<Void,Never>?
    @ObservationIgnored private var monitor: Task<Void,Never>?
    @ObservationIgnored private var health: Task<Void,Never>?
    private var phoneID = ""
    private var sceneSince = Date()
    private var awaitingExit = false
    private var accessError = false
    private var partial = false
    private(set) var active = false
    private(set) var paused = false
    private(set) var closing = false
    private(set) var processing = false
    private(set) var speaking = false
    private(set) var transcript = ""
    private(set) var message = ""
    private(set) var lines: [Line] = []
    private(set) var requests = 0
    private(set) var images = 0
    private(set) var actions = 0
    private(set) var rechecks = 0
    private(set) var preparationMS = 0
    private(set) var responseMS = 0
    private(set) var observedFrames = 0
    var sharing: Bool { active && !paused }
    var recording: Bool { sharing && voice.listening }
    var localSpeech: Bool { voice.usesLocalSpeech }
    var mode: String { options.control ? "Auto" : "Tylko odczyt" }

    func dismissInterrupted() {
        showInterrupted = false
    }

    // Permission dialogs can leave the scene inactive for a few frames.
    // Don't start audio or screen capture until the foreground transition ends.
    private func waitForForeground() async throws {
        for _ in 0..<40 where UIApplication.shared.applicationState == .inactive {
            try await Task.sleep(for:.milliseconds(50))
        }
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else { throw GlideError("Wróć do aplikacji i ponów próbę.") }
    }

    func begin(_ settings: LiveOptions) async throws {
        guard !active, !closing, account.signedIn, !account.selected.isEmpty else { throw GlideError("Wybierz konto i model.") }
        dismissInterrupted()
        defer { if !active { startup.mark(Task.isCancelled ? .cancelled : .failed) } }
        options = settings
        selected = account.selected
        try await waitForForeground()
        if settings.voice { try await voice.authorize(language:settings.language,allowNetwork:settings.networkSpeech,startup:startup) }
        try await waitForForeground()
        startup.mark(.account)
        _ = try await account.access()
        try Task.checkCancellation()
        do {
            startup.mark(.phone)
            try await phone.restorePhone(startup:startup)
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active, phone.readyToStream,
                  let id = phone.session?.id.rawValue else { throw GlideReconnectError.unavailable }
            phoneID = String(describing:id)
            startup.mark(.frame)
            voice.onWords = { [weak self] text,final in self?.heard(text,final:final) }
            voice.onFailure = { [weak self] reason,stage in
                self?.startup.mark(stage)
                self?.pause(reason)
            }
            voice.onPlayback = { [weak self] value in self?.speaking = value }
            if settings.voice { try voice.start(startup:startup) }
        } catch {
            voice.stop()
            if !phone.closing { await phone.stop() }
            throw error
        }
        lines.removeAll()
        requests = 0
        images = 0
        actions = 0
        rechecks = 0
        preparationMS = 0
        responseMS = 0
        observedFrames = 0
        active = true
        paused = false
        accessError = false
        sceneSince = Date()
        // A sideloading tool can remove the widget while re-signing.
        if settings.island, let plugins = Bundle.main.builtInPlugInsURL,
           FileManager.default.fileExists(atPath:plugins.appendingPathComponent("SkydiveActivity.appex").path) {
            startup.mark(.activity)
            activity.setBackgrounded(false)
            activity.start()
        } else if settings.island {
            options.island = false
            startup.mark(.missingWidget)
        }
        LiveControls.stop = { [weak self] in self?.stop() }
        LiveControls.cancel = { [weak self] in self?.cancel() }
        connectFrames()
        idle()
        startup.mark(settings.voice ? .voiceReady : .textReady)
    }

    private func connectFrames() {
        let (frames, signal) = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        phone.liveFrameSignal = signal
        monitor = Task { [weak self] in
            var lastSample = Date.distantPast
            for await _ in frames {
                guard let self, self.active, !Task.isCancelled else { return }
                if let stamp = self.phone.latestFrame?.metadata.receivedAt,
                   stamp.timeIntervalSince(lastSample) >= 0.125, self.sharing {
                    lastSample = stamp
                    self.observedFrames += 1
                }
            }
        }
        if options.voice && options.island { activity.follow(voice) }
        health = Task { [weak self] in
            var lost = 0
            var ticks = 0
            var receivedAudio = false
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                guard let self, self.active else { return }
                guard self.connected else {
                    self.startup.mark(.disconnected)
                    self.stop("Utracono połączenie z telefonem. Sprawdź WireGuard.")
                    return
                }
                if self.sharing {
                    ticks += 1
                    if self.recording && !receivedAudio && self.voice.hasAudio {
                        receivedAudio = true
                        self.startup.mark(.receiving)
                    }
                    if ticks == 10 { self.startup.mark(.stable) }
                }
                if !self.sharing || !self.phone.backgrounded {
                    lost = 0
                } else {
                    lost = self.latest(after:.distantPast) == nil ? lost + 1 : 0
                    if lost >= 4 {
                        self.pause("Brak aktualnego obrazu. Ustaw iPhone’a pionowo i sprawdź połączenie.")
                    }
                }
            }
        }
    }

    private func idle() {
        guard sharing else { return }
        message = options.voice ? "Mów lub wpisz polecenie. Możesz przejść do innej aplikacji." : "Wpisz polecenie i wybierz, gdzie mam je wykonać."
        showListeningState()
    }

    private func showListeningState() {
        if options.voice { activity.update(.sharing) }
        else if let note = SessionNote(.progress,"Czekam na tekst") { activity.update(.feedback(note)) }
    }

    func scene(background: Bool) {
        let changed = phone.backgrounded != background
        if active && changed { startup.mark(background ? .background : .foreground) }
        phone.sceneChanged(isBackground:background,streamingAudio:recording)
        guard changed, active else { return }
        sceneSince = Date()
        activity.setBackgrounded(background)
        if background, awaitingExit { awaitingExit = false; return }
        if processing { cancel() }
        if !background, sharing { activity.ensureActive() }
    }

    func returning() {
        // iOS passes through inactive on its way from background to foreground.
        if phone.backgrounded, sharing, processing { cancel() }
    }

    func pause(_ reason: String = "Udostępnianie i mikrofon są wstrzymane.") {
        guard sharing else { return }
        startup.mark(.paused)
        paused = true
        invalidate()
        voice.stop()
        activity.update(.paused)
        message = reason
    }

    func resume() {
        guard paused, active, !phone.backgrounded else { return }
        guard !accessError, phone.readyToStream, connected else {
            message = "Zakończ sesję, sprawdź połączenie i rozpocznij ponownie."
            return
        }
        do {
            if options.voice {
                try voice.start(startup:startup)
                if options.island { activity.follow(voice) }
            }
            sceneSince = Date()
            paused = false
            startup.mark(.resumed)
            idle()
        } catch { message = error.localizedDescription }
    }

    func stop(_ reason: String = "Sesja zakończona.") {
        guard active else { return }
        startup.mark(.stopping)
        active = false
        paused = false
        closing = true
        invalidate()
        LiveControls.stop = nil
        LiveControls.cancel = nil
        voice.stop()
        activity.end()
        health?.cancel()
        monitor?.cancel()
        phone.liveFrameSignal?.finish()
        phone.liveFrameSignal = nil
        message = reason
        Task { @MainActor in
            if !phone.closing { await phone.stop() }
            startup.mark(.ended)
            closing = false
        }
    }

    private func invalidate() {
        turn.invalidate()
        work?.cancel()
        work = nil
        clearNote?.cancel()
        launcher.cancelLaunch()
        voice.cancelPlayback(restart:sharing)
        partial = false
        transcript = ""
        awaitingExit = false
        processing = false
    }

    func cancel() {
        guard sharing else { return }
        voice.discardPendingWords()
        invalidate()
        idle()
        message = "Przerwano. Czekam na kolejne polecenie."
    }

    func clearHistory() { lines.removeAll(); message = "" }

    private func heard(_ text: String, final: Bool) {
        guard sharing, options.voice else { return }
        if !final {
            if !partial {
                invalidate()
                partial = true
                activity.update(.sharing)
            }
            transcript = text
            return
        }
        partial = false
        submit(text,waitForSwitch:false)
    }

    func submit(_ raw: String, waitForSwitch: Bool) {
        let goal = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard sharing, !goal.isEmpty else { return }
        startup.mark(.command)
        if partial { voice.discardPendingWords() }
        invalidate()
        guard goal.count <= 800 else { message = "Skróć polecenie do 800 znaków."; return }
        let local = LiveShortcut.parse(goal,control:options.control)
        switch local {
        case .stop: stop(); return
        case .pause: pause(); return
        case .cancel: cancel(); return
        default: break
        }
        let lower = goal.lowercased()
        let watching = options.observe && ["obserwuj ","powiadom mnie gdy ","watch "].contains { lower.hasPrefix($0) }
        let token = turn.begin(control:options.control,watching:watching)
        let history = lines.suffix(8).map { ($0.user ? "User: " : "Assistant: ") + String($0.text.prefix(450)) }.joined(separator:"\n")
        remember(goal,user:true)
        processing = true
        let open = options.control && !watching && ["otwórz ","uruchom ","open ","launch "].contains { lower.hasPrefix($0) }
        let switches = local == .home || local == .maps || local == .spotify || local == .clock || open
        awaitingExit = !phone.backgrounded && (waitForSwitch || switches)
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try self.check(token)
                if self.awaitingExit, !switches {
                    self.progress("Przejdź do aplikacji w ciągu 15 sekund.")
                    try await self.waitForExit(token,seconds:15)
                }
                if let local {
                    try await self.shortcut(local,token:token)
                    self.complete("Polecenie przekazane. Sprawdź ekran.",token:token,speak:false)
                    return
                }
                var steps = [String]()
                if open, !self.phone.backgrounded {
                    try await self.shortcut(.home,token:token)
                    steps.append("Home")
                    try await self.waitForExit(token,seconds:3)
                }
                self.awaitingExit = false
                try await self.decide(goal:goal,history:history,steps:steps,watching:watching,token:token)
            } catch {
                guard self.turn.accepts(token) else { return }
                if let issue = error as? PlanStream.Failure, [.limit,.authorization,.unavailable].contains(issue) {
                    self.accessError = true
                    self.pause(PlanService.message(error))
                    return
                }
                self.complete(PlanService.message(error),token:token,speak:false,problem:true)
            }
        }
    }

    private func waitForExit(_ token: UInt64, seconds: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by:.seconds(seconds))
        while !phone.backgrounded {
            try check(token)
            if ContinuousClock.now >= deadline { throw GlideError("Nie przełączono aplikacji. Spróbuj jeszcze raz.") }
            try await Task.sleep(for:.milliseconds(45))
        }
        awaitingExit = false
    }

    private var connected: Bool {
        guard let session = phone.session else { return false }
        return phone.hasSession && String(describing:session.id.rawValue) == phoneID
    }

    private func check(_ token: UInt64) throws {
        try Task.checkCancellation()
        guard sharing, turn.accepts(token) else { throw CancellationError() }
        guard UIApplication.shared.isProtectedDataAvailable, connected else {
            throw GlideError("Utracono połączenie z iPhonem. Zakończ sesję i połącz się ponownie.")
        }
    }

    private func remember(_ text: String,user: Bool) {
        lines.append(.init(user:user,text:text))
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
    }

    private func progress(_ text: String) {
        message = text
        if let note = SessionNote(.progress,text) { activity.update(.feedback(note)) }
    }

    private func complete(_ text: String,token: UInt64,speak: Bool,problem: Bool = false) {
        guard sharing, turn.accepts(token) else { return }
        turn.invalidate()
        work = nil
        processing = false
        awaitingExit = false
        message = text
        remember(text,user:false)
        if let note = SessionNote(problem ? .help : .reply,text) {
            _ = activity.requestReply(note.islandPreview(hidden:options.hidden),hidden:options.hidden)
        }
        if speak && options.spoken && options.voice {
            startup.mark(.playback)
            voice.speak(text)
        }
        clearNote = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(7)) } catch { return }
            if self?.sharing == true { self?.showListeningState() }
        }
    }

    private func latest(after: Date) -> LiveStill? {
        guard let frame = phone.latestFrame, frame.metadata.orientation == .portrait,
              frame.image.width < frame.image.height, frame.metadata.receivedAt > max(sceneSince,after),
              (0...1.5).contains(-frame.metadata.receivedAt.timeIntervalSinceNow) else { return nil }
        return LiveStill(image:frame.image,received:frame.metadata.receivedAt)
    }

    /// Reuse a current frame immediately. After a gesture, prefer two
    /// comparable frames, but let the model inspect a live animation too.
    /// No proposed input can skip the independent pre-delivery review.
    private func settled(_ token: UInt64,after: Date) async throws -> LiveStill {
        let start = ContinuousClock.now
        let until = start.advanced(by:.seconds(2))
        var previous: [UInt8]?
        var last = max(after,sceneSince.addingTimeInterval(0.18))
        while ContinuousClock.now < until {
            try check(token)
            if let next = latest(after:last), -next.received.timeIntervalSinceNow <= 0.6 {
                if after == .distantPast { return next }
                let sample = PlanAgent.sample(next.image)
                if let previous, LiveScreen.unchanged(previous,sample) ||
                    ContinuousClock.now >= start.advanced(by:.milliseconds(420)) { return next }
                previous = sample
                last = next.received
            }
            try await Task.sleep(for:.milliseconds(24))
        }
        throw GlideError("Brak świeżego obrazu. Trzymaj telefon pionowo i sprawdź WireGuard.")
    }

    private func changed(_ token: UInt64, from sample: [UInt8], until: ContinuousClock.Instant) async throws -> LiveStill {
        var stamp = Date()
        while ContinuousClock.now < until {
            try check(token)
            try await Task.sleep(for:.milliseconds(125))
            if let next = latest(after:stamp) {
                stamp = next.received
                guard LiveScreen.changedForObservation(sample,PlanAgent.sample(next.image)) else { continue }
                let stable = try await settled(token,after:stamp)
                if LiveScreen.changedForObservation(sample,PlanAgent.sample(stable.image)) { return stable }
            }
        }
        throw GlideError("Obserwacja zakończona bez wykrycia oczekiwanej zmiany.")
    }

    private func decide(goal: String, history: String, steps: [String], watching: Bool, token: UInt64) async throws {
        var events = steps
        var sent = 0
        let until = ContinuousClock.now.advanced(by:.seconds(30))
        var next: LiveStill?
        var after = steps.isEmpty ? Date.distantPast : Date().addingTimeInterval(0.12)
        var lastAction: PhoneAction?
        var lastSample = [UInt8]()
        let controlDeadline = ContinuousClock.now.advanced(by:.seconds(120))
        var refreshed = false
        if watching && !phone.backgrounded { throw GlideError("Wydaj polecenie „Obserwuj” w aplikacji, którą mam widzieć.") }
        while true {
            try check(token)
            let outside = phone.backgrounded
            let canAct = outside && turn.remaining > 0 && !watching
            let fast = canAct && options.fast
            if canAct && ContinuousClock.now >= controlDeadline {
                throw GlideError("Zatrzymano długie zadanie. Sprawdź ekran przed kontynuacją.")
            }
            progress(watching ? "Obserwuję ekran…" : refreshed ? "Sprawdzam nowy widok…" : "Sprawdzam…")
            let access = try await account.access()
            try check(token)
            let preparing = ProcessInfo.processInfo.systemUptime
            let still: LiveStill?
            if outside {
                if let next { still = next }
                else { still = try await settled(token,after:after) }
            } else { still = nil }
            let sample = (canAct || watching) ? (still.map { PlanAgent.sample($0.image) } ?? []) : []
            let data = try await still?.encode(fast:fast)
            try check(token)
            preparationMS = data == nil ? 0 : Int((ProcessInfo.processInfo.systemUptime-preparing)*1000)
            guard outside == phone.backgrounded else { throw GlideError("Zmieniono widok.") }
            let note = refreshed ? "The previous proposal was discarded BEFORE delivery. Reassess the new screen. Do not rely on old coordinates." : ""
            let text = """
            Recent conversation (context only):
            \(history)
            Actions already attempted for this request: \(events.joined(separator:", ")).
            \(note)
            Current request: \(goal)
            """
            let start = ProcessInfo.processInfo.systemUptime
            requests += 1
            if data != nil { images += 1 }
            sent += 1
            startup.mark(.model)
            let result = try await PlanService.request(access:access,model:selected,
                instructions:LivePrompt.rules(control:canAct,image:outside,watching:watching),text:text,jpeg:data,fast:fast)
            try check(token)
            startup.mark(.reply)
            responseMS = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            let step = try PlanStep.decodeReply(result)
            if watching, step.action == "wait" {
                guard sent < 5, ContinuousClock.now < until else { throw GlideError("Koniec obserwacji. Nie potwierdzono zdarzenia.") }
                progress("Czekam na zmianę ekranu…")
                try await Task.sleep(for:.milliseconds(600))
                next = try await changed(token,from:sample,until:until)
                continue
            }
            let action = try step.checked(goal:goal,allowInput:canAct,horizontal:true)
            if case .finish = action {
                complete(step.message,token:token,speak:true)
                return
            }
            guard let still, canAct, phone.backgrounded, phone.inputReady else {
                throw GlideError("Sterowanie telefonem jest chwilowo niedostępne.")
            }
            let current = try await settled(token,after:.distantPast)
            try check(token)
            guard current.image.width == still.image.width, current.image.height == still.image.height,
                  current.received >= still.received, phone.backgrounded,
                  ContinuousClock.now < controlDeadline else {
                throw GlideError("Zmieniono wymiary ekranu lub upłynął czas zadania.")
            }
            let recent = current.received == still.received ? sample : PlanAgent.sample(current.image)
            switch turn.review(token,action:action,proposed:sample,latest:recent,age:-still.received.timeIntervalSinceNow) {
            case .refresh:
                // Discard the old coordinates. No input has been reserved or sent.
                rechecks += 1
                startup.mark(.refresh)
                next = nil
                refreshed = true
                after = current.received
                continue
            case .stop:
                throw GlideError("Nie udało się potwierdzić celu po odświeżeniu. Zatrzymano sterowanie.")
            case .deliver: break
            }
            if let lastAction, LiveScreen.sameGesture(lastAction,action),
               LiveScreen.unchanged(lastSample,sample,action:action) {
                throw GlideError("Ekran nie zareagował. Nie powtarzam tego samego gestu.")
            }
            refreshed = false
            progress("Wykonuję ruch…")
            try await deliver(action,token:token,frame:current,verified:recent)
            lastAction = action
            lastSample = recent
            switch action {
            case let .tap(x,y): events.append("tap at (\(Int(x*100))%, \(Int(y*100))%)")
            case .swipe: events.append(step.action)
            default: events.append(action.kind)
            }
            after = Date().addingTimeInterval(0.06)
            if turn.remaining == 0 {
                complete("Zatrzymano długie zadanie po \(LiveTurn.actionCeiling) krokach. Sprawdź ekran.",token:token,speak:false)
                return
            }
        }
    }

    private func shortcut(_ local: LiveShortcut, token: UInt64) async throws {
        progress("Wykonuję polecenie…")
        if let swipe = local.swipe {
            guard phone.backgrounded else { throw GlideError("Przejdź do aplikacji, którą chcesz przewinąć.") }
            let frame = try await settled(token,after:.distantPast)
            try await deliver(swipe,token:token,frame:frame)
            return
        }
        let app: QuickLaunch?
        switch local {
        case .home: app = nil
        case .clock: app = .clock
        case .maps: app = .maps
        case .spotify: app = .spotify
        default: throw PlanStream.Failure.invalid
        }
        try check(token)
        let state = UIApplication.shared.applicationState
        guard state == (phone.backgrounded ? .background : .active),
              let device = phone.session, phone.inputReady, latest(after:.distantPast) != nil,
              turn.reserve(token) else { throw GlideError("Telefon nie jest jeszcze gotowy.") }
        if let app {
            let (opened,_) = try await launcher.openApp(app) {
                self.sharing && self.turn.accepts(token) && self.connected && UIApplication.shared.isProtectedDataAvailable
            }
            guard opened else { throw GlideError("Nie udało się potwierdzić otwarcia. Otwórz aplikację ręcznie.") }
        } else {
            try await device.command(.buttonTap(.home))
        }
        try check(token)
        actions += 1
        activity.performedAction()
    }

    private func deliver(_ action: PhoneAction,token: UInt64,frame: LiveStill,verified: [UInt8]? = nil) async throws {
        try check(token)
        guard let device = phone.session, phone.backgrounded, phone.inputReady,
              action.inputValidationError == nil, turn.reserve(token) else { throw PlanStream.Failure.invalid }
        let width = frame.image.width, height = frame.image.height
        var began = false
        try await PhoneInputDelivery.deliver(action,settleVertical:true,contextIsValid:{
            guard self.sharing, self.turn.accepts(token), self.phone.backgrounded, self.phone.inputReady,
                  self.connected, UIApplication.shared.applicationState == .background,
                  UIApplication.shared.isProtectedDataAvailable,
                  let current = self.latest(after:.distantPast) else { return false }
            guard current.image.width == width, current.image.height == height else { return false }
            if !began, let verified, current.received != frame.received {
                return current.received > frame.received &&
                    LiveScreen.unchanged(verified,PlanAgent.sample(current.image),action:action)
            }
            return true
        },send:{ event in
            began = true
            try await device.command(CellUseRuntime.nativeCommand(event,width:width,height:height))
        })
        try check(token)
        actions += 1
        activity.performedAction()
    }
}
