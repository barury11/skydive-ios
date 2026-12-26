@preconcurrency import Speech
@preconcurrency import AVFoundation
import Foundation
import Accelerate

/// Only this sink touches recognition requests on the audio thread. No audio leaves the
/// tap other than through Apple's recognizer, with a policy chosen before the session.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var levels: UInt64 = 0
    private var lastBuffer: TimeInterval = 0
    private var lastVoice: TimeInterval = 0
    func attach(_ next: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let old = request
        request = next
        levels = 0
        lastVoice = 0
        lock.unlock()
        old?.endAudio()
    }
    var reading: (level: UInt64, buffer: TimeInterval, voice: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        return (levels,lastBuffer,lastVoice)
    }
    func tap() -> AVAudioNodeTapBlock {
        { @Sendable [weak self] buffer, _ in
            guard let self, buffer.frameLength > 0, buffer.format.channelCount > 0,
                  let channel = buffer.floatChannelData else { return }
            var rms: Float = 0
            vDSP_rmsqv(channel[0],1,&rms,vDSP_Length(buffer.frameLength))
            let value = UInt64(min(15, max(0, rms.isFinite ? rms * 180 : 0)))
            let time = ProcessInfo.processInfo.systemUptime
            self.lock.lock()
            defer { self.lock.unlock() }
            self.lastBuffer = time
            guard let input = self.request else { return }
            if rms > 0.012 { self.lastVoice = time }
            self.levels = (self.levels << 4) | value
            input.append(buffer)
        }
    }
}

@MainActor final class LiveVoice {
    private let feed = SpeechFeed()
    private var engine: AVAudioEngine?
    private let speaker = AVSpeechSynthesizer()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var endpoint, renewal, playback, watchdog: Task<Void,Never>?
    private var revision = UInt64(0)
    private var partial = ""
    private var local = true
    private var language = "pl-PL"
    private var failures = 0
    private var started = 0.0
    var onWords: ((String,Bool) -> Void)?
    var onFailure: ((String) -> Void)?
    var onPlayback: ((Bool) -> Void)?
    var waveformSnapshot: UInt64 { feed.reading.level }
    var listening: Bool { engine != nil }
    var usesLocalSpeech: Bool { local }

    func authorize(language: String, allowNetwork: Bool, startup: SessionStartup) async throws {
        startup.mark(.microphone)
        guard await AVAudioApplication.requestRecordPermission() else {
            throw GlideError("Zezwól na mikrofon w Ustawieniach iOS albo wybierz tryb tekstowy.")
        }
        try Task.checkCancellation()
        startup.mark(.speech)
        let allowed: Bool
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: allowed = true
        case .notDetermined:
            allowed = await SpeechPermission.ask { @Sendable reply in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in
                    reply(status == .authorized)
                }
            }
        default: allowed = false
        }
        try Task.checkCancellation()
        guard allowed else { throw GlideError("Zezwól na rozpoznawanie mowy w ustawieniach iOS albo wyłącz Mikrofon w aplikacji.") }
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:language)), recognizer.isAvailable
        else { throw GlideError("Rozpoznawanie mowy jest niedostępne. Sprawdź język lub użyj tekstu.") }
        local = recognizer.supportsOnDeviceRecognition
        guard local || allowNetwork else {
            throw GlideError("Brak lokalnej mowy dla tego języka. Sprawdź dyktowanie iOS, wybierz tekst lub zezwól na rozpoznawanie przez Apple w ustawieniach aplikacji.")
        }
        self.language = language
        self.recognizer = recognizer
    }

    func start(startup: SessionStartup? = nil) throws {
        startup?.mark(.audio)
        guard engine == nil, recognizer != nil else { throw GlideError("Mikrofon nie jest gotowy.") }
        guard !AVAudioApplication.shared.isInputMuted else { throw GlideError("Włącz mikrofon w centrum sterowania.") }
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker,.allowBluetoothHFP,.mixWithOthers])
        try? audio.setPreferredIOBufferDuration(0.01)
        try audio.setActive(true)
        let next = AVAudioEngine()
        guard audio.isInputAvailable, PlanStartMicrophone(next, feed.tap()) else {
            try? audio.setActive(false,options:.notifyOthersOnDeactivation)
            throw GlideError("Mikrofon niedostępny. Sprawdź słuchawki i spróbuj ponownie albo wyłącz Mikrofon w aplikacji.")
        }
        engine = next
        startup?.mark(.dictation)
        failures = 0
        listen()
        let origin = ProcessInfo.processInfo.systemUptime
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                guard let self, let engine = self.engine else { return }
                if !engine.isRunning || AVAudioApplication.shared.isInputMuted ||
                    ProcessInfo.processInfo.systemUptime - max(origin,self.feed.reading.buffer) > 3 {
                    self.onFailure?("Przerwano dźwięk. Sprawdź mikrofon i wznów sesję.")
                    return
                }
            }
        }
    }

    private func resetRecognition() {
        revision &+= 1
        endpoint?.cancel()
        renewal?.cancel()
        feed.attach(nil)
        task?.cancel()
        task = nil
        partial = ""
    }

    private func listen() {
        guard engine != nil, let recognizer else { return }
        resetRecognition()
        let id = revision
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = local
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = language == "pl-PL" ? ["Ekran główny","przewiń","anuluj","Spotify","Zegar"] : ["Home screen","Spotify"]
        feed.attach(request)
        started = ProcessInfo.processInfo.systemUptime
        task = recognizer.recognitionTask(with:request,resultHandler:Self.handler { [weak self] text,final,error in
            guard let self, self.revision == id else { return }
            self.receive(text,final:final,error:error)
        })
        // Recreate a quiet recognition request before recognizer duration limits.
        renewal = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(48)) } catch { return }
            guard let self, self.revision == id, self.partial.isEmpty else { return }
            self.listen()
        }
    }

    nonisolated private static func handler(_ handle: @escaping @MainActor @Sendable (String,Bool,Bool) -> Void)
      -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result,error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in handle(text,final,failed) }
        }
    }

    private func receive(_ raw: String, final: Bool, error: Bool) {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if error {
            let early = ProcessInfo.processInfo.systemUptime - started < 3
            failures = early ? failures + 1 : 0
            resetRecognition()
            guard failures < 3 else {
                onFailure?("Rozpoznawanie mowy nie działa. Sprawdź język i dyktowanie iOS.")
                return
            }
            renewal = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
                self?.listen()
            }
            return
        }
        if !text.isEmpty, text != partial {
            partial = text
            failures = 0
            onWords?(text,false)
            guard engine != nil else { return }
            endpoint?.cancel()
            let id = revision
            endpoint = Task { [weak self] in
                do {
                    try await Task.sleep(for:.milliseconds(610))
                    // Give a word still being spoken time to reach the recognizer.
                    for _ in 0..<8 {
                        guard let self, id == self.revision else { return }
                        if ProcessInfo.processInfo.systemUptime - self.feed.reading.voice > 0.28 { break }
                        try await Task.sleep(for:.milliseconds(90))
                    }
                } catch { return }
                guard let self, id == self.revision else { return }
                self.finishTurn()
            }
        }
        if final { finishTurn() }
    }

    private func finishTurn() {
        let text = partial
        listen()
        if !text.isEmpty { onWords?(text,true) }
    }

    func speak(_ text: String) {
        guard engine != nil else { return }
        cancelPlayback(restart:false)
        resetRecognition()
        onPlayback?(true)
        let utterance = AVSpeechUtterance(string:text)
        utterance.voice = AVSpeechSynthesisVoice(language:language)
        speaker.usesApplicationAudioSession = true
        speaker.speak(utterance)
        playback = Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(220))
                while self?.speaker.isSpeaking == true { try await Task.sleep(for:.milliseconds(60)) }
                try await Task.sleep(for:.milliseconds(180))
            } catch { return }
            self?.playback = nil
            self?.onPlayback?(false)
            self?.listen()
        }
    }

    func cancelPlayback(restart: Bool = true) {
        guard playback != nil else { return }
        playback?.cancel()
        playback = nil
        speaker.stopSpeaking(at:.immediate)
        onPlayback?(false)
        if restart { listen() }
    }

    func discardPendingWords() {
        if engine != nil && playback == nil && !partial.isEmpty { listen() }
    }

    func stop() {
        cancelPlayback(restart:false)
        watchdog?.cancel()
        resetRecognition()
        guard let engine else { return }
        self.engine = nil
        PlanStopMicrophone(engine)
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}
