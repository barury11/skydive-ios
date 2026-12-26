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
    let voice, spoken, hidden: Bool
    let control, useModel: Bool
    var island = true
}

@MainActor @Observable final class LiveSession {
    struct Line: Identifiable {
        let id = UUID()
        let user: Bool
        let text: String
    }
    let phone = ProbeModel()
    let model = LocalModel()
    private let vision = LocalVision()
    private let activity = SessionActivity()
    let startup = SessionStartup()
    private(set) var showInterrupted = true
    var interruptedStage: String? { showInterrupted ? startup.interrupted?.rawValue : nil }
    private let voice = LiveVoice()
    private let launcher = PairedLauncher()
    private var options = LiveOptions(language:"pl-PL",voice:true,spoken:true,hidden:false,control:false,useModel:false)
    private var turn = LiveTurn()
    @ObservationIgnored private var work: Task<Void,Never>?
    @ObservationIgnored private var clearNote: Task<Void,Never>?
    @ObservationIgnored private var monitor: Task<Void,Never>?
    @ObservationIgnored private var health: Task<Void,Never>?
    private var phoneID = ""
    private var sceneSince = Date()
    private var awaitingExit = false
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
    private(set) var observedFrames = 0
    var sharing: Bool { active && !paused }
    var recording: Bool { sharing && voice.listening }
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
        guard !active, !closing else { throw GlideError("Sesja już trwa.") }
        dismissInterrupted()
        defer { if !active { startup.mark(Task.isCancelled ? .cancelled : .failed) } }
        options = settings
        try await waitForForeground()
        if settings.voice { try await voice.authorize(language:settings.language,startup:startup) }
        try await waitForForeground()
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
        observedFrames = 0
        active = true
        paused = false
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
        guard phone.readyToStream, connected else {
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
        Task { await model.engine.unload() }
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

    func memoryWarning() {
        if sharing { pause("Mało pamięci. Zwolniłem model. Wznów sesję, żeby kontynuować.") }
        model.cancel()
        Task { await model.engine.unload() }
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
        voice.discardPendingWords()
        invalidate()
        guard goal.count <= 800 else { message = "Skróć polecenie do 800 znaków."; return }
        let local = LiveShortcut.parse(goal,control:options.control)
        switch local {
        case .stop: stop(); return
        case .pause: pause(); return
        case .cancel: cancel(); return
        default: break
        }
        let commands = LocalCommand.parse(goal)
        guard !commands.isEmpty else { message = "Podziel zadanie na krótsze, pełne polecenia."; return }
        guard options.control || !commands.contains(where:\.needsControl) else {
            message = "Trwa tryb odczytu. Do gestów włącz sterowanie przed rozpoczęciem sesji."
            return
        }
        let token = turn.begin(control:options.control)
        remember(goal,user:true)
        processing = true
        awaitingExit = !phone.backgrounded && (waitForSwitch || commands.first?.changesApp == true)
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try self.check(token)
                if self.awaitingExit, commands.first?.changesApp != true {
                    self.progress("Przejdź do aplikacji w ciągu 15 sekund.")
                    try await self.waitForExit(token,seconds:15)
                }
                let deadline = ContinuousClock.now.advanced(by:.seconds(60))
                var reply = "Gotowe."
                for (index,command) in commands.enumerated() {
                    try self.check(token)
                    guard ContinuousClock.now < deadline else { throw GlideError("Minął czas zadania.") }
                    if index > 0 { try await Task.sleep(for:.milliseconds(420)) }
                    try self.check(token)
                    reply = try await self.execute(command,token:token)
                }
                try self.check(token)
                self.complete(reply,token:token,speak:true)
            } catch {
                guard self.turn.accepts(token) else { return }
                self.complete(error.localizedDescription,token:token,speak:true,problem:true)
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
                let sample = LocalVision.sample(next.image)
                if let previous, LiveScreen.unchanged(previous,sample) ||
                    ContinuousClock.now >= start.advanced(by:.milliseconds(420)) { return next }
                previous = sample
                last = next.received
            }
            try await Task.sleep(for:.milliseconds(24))
        }
        throw GlideError("Brak świeżego obrazu. Trzymaj telefon pionowo i sprawdź WireGuard.")
    }

    private func labels(_ token:UInt64, after:Date = .distantPast) async throws -> (LiveStill,[ScreenLabel]) {
        guard phone.backgrounded else { throw GlideError("Przejdź do aplikacji, której ekran mam odczytać.") }
        progress("Czytam ekran…")
        let frame = try await settled(token,after:after)
        let labels = try await vision.read(frame)
        try check(token)
        images += 1
        guard phone.backgrounded, !labels.isEmpty else { throw GlideError("Nie widzę czytelnych napisów.") }
        guard !ScreenLabel.privateScreen(labels) else { throw GlideError("Ten ekran może zawierać dane prywatne. Obsłuż go ręcznie.") }
        return (frame,labels)
    }

    private func execute(_ command: LocalCommand, token:UInt64) async throws -> String {
        try check(token)
        switch command {
        case .shortcut(let quick):
            try await shortcut(quick,token:token)
            if awaitingExit { try await waitForExit(token,seconds:4) }
            return "Gest wykonany."
        case .launch(let app):
            guard !ScreenLabel.sensitive(app) else { throw GlideError("Otwórz tę aplikację ręcznie.") }
            try await shortcut(.home,token:token)
            if awaitingExit { try await waitForExit(token,seconds:4) }
            try await Task.sleep(for:.milliseconds(480))
            return try await tapLabel(app, semantic:false, token:token, after:Date())
        case .tap(let title):
            return try await tapLabel(title,semantic:false,token:token)
        case .choose(let goal):
            return try await tapLabel(goal,semantic:true,token:token)
        case .read:
            let (_,screen) = try await labels(token)
            return String(screen.map(\.text).joined(separator:". ").prefix(450))
        case .ask(let question):
            guard options.useModel else { throw GlideError("Do pytań pobierz Qwen. Bez modelu powiedz np. „przeczytaj ekran”.") }
            var visible = [String]()
            if phone.backgrounded {
                let (_,screen) = try await labels(token)
                visible = screen.map(\.text)
            }
            progress("Qwen myśli…")
            startup.mark(.model)
            requests += 1
            let answer = try await model.engine.answer(question,labels:visible)
            try check(token)
            startup.mark(.reply)
            return answer
        }
    }

    private func tapLabel(_ goal:String, semantic:Bool, token:UInt64, after:Date = .distantPast) async throws -> String {
        guard !ScreenLabel.sensitive(goal) else { throw GlideError("Tę czynność wykonaj ręcznie.") }
        let (source,screen) = try await labels(token,after:after)
        let matches = ScreenLabel.matching(goal,in:screen)
        guard matches.count <= 1 else { throw GlideError("Widzę kilka takich samych napisów. Wybierz ręcznie.") }
        let target: ScreenLabel
        if let match = matches.first {
            target = match
        } else {
            guard semantic, options.useModel else {
                throw GlideError("Nie widzę dokładnie takiego napisu. Pokaż go na ekranie lub powiedz „wybierz” i opisz opcję.")
            }
            let candidates = Array(screen.filter { $0.tappable && ScreenLabel.matching($0.text,in:screen).count == 1 }.prefix(24))
            progress("Qwen szuka opcji…")
            startup.mark(.model)
            requests += 1
            guard let choice = try await model.engine.choose(goal,labels:candidates.map(\.text)) else {
                throw GlideError("Nie rozpoznaję właściwej opcji. Podaj dokładny napis.")
            }
            try check(token)
            startup.mark(.reply)
            target = candidates[choice.index]
            guard choice.automatic else {
                // End the entire chain. A suggestion must never become input on its own.
                throw GlideError("Proponuję „\(target.text)”. Jeśli to dobra opcja, powiedz „kliknij \(target.text)”.")
            }
        }
        guard target.tappable, -source.received.timeIntervalSinceNow < 25 else {
            throw GlideError("Za późno na gest lub przycisk wymaga ręcznego wyboru.")
        }
        // Re-read the label and its position after inference. Never reuse old coordinates.
        let (verification,updated) = try await labels(token,after:source.received)
        guard let fresh = target.verified(in:updated) else {
            throw GlideError("Nie potwierdzam położenia przycisku. Powtórz polecenie.")
        }
        let action = PhoneAction.tap(x:fresh.x,y:fresh.y)
        let current = try await settled(token,after:.distantPast)
        try check(token)
        let pixels = LocalVision.sample(current.image)
        guard current.image.width == verification.image.width, current.image.height == verification.image.height,
              current.received >= verification.received,
              turn.review(token,action:action,proposed:LocalVision.sample(verification.image),latest:pixels,
                          age:-verification.received.timeIntervalSinceNow) == .deliver else {
            throw GlideError("Przycisk zmienił położenie. Spróbuj ponownie.")
        }
        try await deliver(action,token:token,frame:current,verified:pixels)
        return "Stuknięto w „\(fresh.text)”."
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
        default: throw GlideError("Sterowanie jest niedostępne.")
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
              action.inputValidationError == nil, turn.reserve(token) else { throw GlideError("Sterowanie jest niedostępne.") }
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
                    LiveScreen.unchanged(verified,LocalVision.sample(current.image),action:action)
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
