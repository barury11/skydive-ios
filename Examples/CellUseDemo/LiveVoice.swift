@preconcurrency import AVFoundation
import Foundation
import Accelerate
import CellUse

private struct VoicePacket: Sendable {
    let audio: [Float]
    let rms: Float
    let time, rate: Double
}

// Copy only the input channel. Model work never runs in the audio callback.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var levels: UInt64 = 0
    private var lastBuffer: TimeInterval = 0
    private var stream: AsyncStream<VoicePacket>.Continuation?
    func attach(_ next: AsyncStream<VoicePacket>.Continuation?) {
        lock.lock()
        let old = stream
        stream = next
        levels = 0
        lock.unlock()
        old?.finish()
    }
    var reading: (level: UInt64, buffer: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        return (levels,lastBuffer)
    }
    func tap() -> AVAudioNodeTapBlock {
        { @Sendable [weak self] buffer, _ in
            guard let self, buffer.frameLength > 0, buffer.format.channelCount > 0,
                  let channel = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            let stride = buffer.stride
            var rms: Float = 0
            vDSP_rmsqv(channel[0],vDSP_Stride(stride),&rms,vDSP_Length(count))
            guard rms.isFinite else { return }
            let value = UInt64(min(15, max(0, rms * 180)))
            let time = ProcessInfo.processInfo.systemUptime
            self.lock.lock()
            self.lastBuffer = time
            self.levels = (self.levels << 4) | value
            let stream = self.stream
            self.lock.unlock()
            guard let stream else { return }
            let pcm = stride == 1 ? Array(UnsafeBufferPointer(start:channel[0],count:count)) :
                (0..<count).map { channel[0][$0*stride] }
            stream.yield(VoicePacket(audio:pcm,rms:rms,time:time,rate:buffer.format.sampleRate))
        }
    }
}

@MainActor final class LiveVoice {
    private let feed = SpeechFeed()
    private var engine: AVAudioEngine?
    private let speaker = AVSpeechSynthesizer()
    private let transcriber = LocalTranscriber()
    private var recognition, playback, watchdog: Task<Void,Never>?
    private var revision = UInt64(0)
    private var language = "pl-PL"
    private var started = 0.0
    var onWords: ((String,Bool) -> Void)?
    var onFailure: ((String, SessionStartup.Stage) -> Void)?
    var onPlayback: ((Bool) -> Void)?
    var waveformSnapshot: UInt64 { feed.reading.level }
    var listening: Bool { engine != nil }
    var hasAudio: Bool { engine != nil && feed.reading.buffer >= started }

    func authorize(language: String, startup: SessionStartup) async throws {
        startup.mark(.microphone)
        guard await AVAudioApplication.requestRecordPermission() else {
            throw GlideError("Zezwól na mikrofon w Ustawieniach iOS albo wybierz tryb tekstowy.")
        }
        try Task.checkCancellation()
        startup.mark(.speech)
        try await transcriber.prepare()
        self.language = language
    }

    func start(startup: SessionStartup? = nil) throws {
        startup?.mark(.audio)
        guard engine == nil, language == "pl-PL" else { throw GlideError("Mikrofon lub dyktowanie nie jest gotowe.") }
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
        started = ProcessInfo.processInfo.systemUptime
        guard listen() else {
            stop()
            throw GlideError("Nie uruchomiono nasłuchiwania. Sprawdź język lub użyj trybu tekstowego.")
        }
        let origin = ProcessInfo.processInfo.systemUptime
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                guard let self, let engine = self.engine else { return }
                if !engine.isRunning || AVAudioApplication.shared.isInputMuted ||
                    ProcessInfo.processInfo.systemUptime - max(origin,self.feed.reading.buffer) > 3 {
                    self.onFailure?("Przerwano dźwięk. Sprawdź mikrofon i wznów sesję.",.audioFailed)
                    return
                }
            }
        }
    }

    private func resetRecognition() {
        revision &+= 1
        recognition?.cancel()
        recognition = nil
        feed.attach(nil)
    }

    @discardableResult private func listen() -> Bool {
        guard engine != nil else { return false }
        resetRecognition()
        let id = revision
        let (packets,sink) = AsyncStream<VoicePacket>.makeStream(bufferingPolicy:.bufferingNewest(24))
        feed.attach(sink)
        recognition = Task { [weak self, transcriber] in
            var gate = VoiceGate()
            var last = 0.0
            for await packet in packets {
                guard !Task.isCancelled, self?.revision == id else { return }
                if last > 0 && packet.time-last > 0.30 { gate = VoiceGate() }
                last = packet.time
                guard let utterance = gate.append(packet.audio,rate:packet.rate,rms:packet.rms) else { continue }
                self?.feed.attach(nil)
                do {
                    let text = try await transcriber.recognize(utterance,rate:packet.rate)
                    guard !Task.isCancelled, let self, self.revision == id else { return }
                    self.recognition = nil
                    self.listen()
                    guard !text.isEmpty else { return }
                    self.onWords?(text,true)
                } catch {
                    guard !Task.isCancelled, let self, self.revision == id else { return }
                    self.onFailure?(error.localizedDescription,.speechFailed)
                }
                return
            }
        }
        return true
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
        if engine != nil && playback == nil { listen() }
    }

    func stop() {
        cancelPlayback(restart:false)
        watchdog?.cancel()
        Task { await transcriber.unload() }
        resetRecognition()
        guard let engine else { return }
        self.engine = nil
        PlanStopMicrophone(engine)
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}
