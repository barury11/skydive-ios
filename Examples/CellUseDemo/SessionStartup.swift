import Foundation
import Observation

// The system may answer on any queue. Only the Boolean crosses back to the caller.
enum SpeechPermission {
    static func ask(_ request: @Sendable (@escaping @Sendable (Bool) -> Void) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            request { @Sendable granted in continuation.resume(returning: granted) }
        }
    }
}

// Only fixed codes and relative times. Never accept arbitrary log messages,
// pictures, transcripts, device identifiers, model output or account data.
@MainActor @Observable final class SessionStartup {
    enum Stage: String, Codable {
        case prompt = "pytanie o rozpoczęcie"
        case confirmed = "potwierdzono start"
        case microphone = "zgoda na mikrofon"
        case speech = "rozpoznawanie mowy"
        case account = "dostęp do modelu"
        case phone = "połączenie z iPhonem"
        case tunnel = "sprawdzanie WireGuard"
        case discovery = "wyszukiwanie telefonu"
        case capture = "oczekiwanie na pierwszy obraz"
        case frame = "odebrano obraz"
        case audio = "uruchamianie mikrofonu"
        case dictation = "uruchamianie dyktowania"
        case activity = "uruchamianie Live Activity"
        case missingWidget = "brak rozszerzenia Live Activity"
        case voiceReady = "sesja z mikrofonem"
        case textReady = "sesja tekstowa"
        case receiving = "mikrofon przekazuje dźwięk"
        case background = "przejście do tła"
        case foreground = "powrót na ekran"
        case command = "przyjęto polecenie"
        case model = "wysyłanie do modelu"
        case reply = "odebrano odpowiedź"
        case refresh = "ponowna ocena zmienionego ekranu"
        case playback = "czytanie odpowiedzi"
        case paused = "pauza"
        case resumed = "wznowienie"
        case stopping = "zamykanie"
        case ended = "zakończono"
        case cancelled = "anulowano"
        case failed = "błąd uruchamiania"
        case disconnected = "utrata połączenia"
        case audioFailed = "przerwano dźwięk"
        case speechFailed = "błąd dyktowania"
        case reset = "reset usług audio"
        case memory = "ostrzeżenie o pamięci"
        case viewReady = "wyświetlono sesję"
        case stable = "sesja aktywna po 10 s"
        case test = "test głosu bez obrazu"
        case testOK = "test głosu zakończony"
        case testFailed = "test głosu nieudany"

        var finished: Bool {
            switch self {
            case .ended, .failed, .cancelled, .testOK, .testFailed: return true
            default: return false
            }
        }
    }

    private struct Entry: Codable {
        let stage: Stage
        let ms: Int
    }
    private let file: URL
    private var entries: [Entry] = []
    private var origin = ProcessInfo.processInfo.systemUptime
    private(set) var interrupted: Stage?
    private(set) var writeFailed = false

    init(directory: URL = URL.applicationSupportDirectory) {
        let url = directory.appendingPathComponent("plan-session-events.json")
        file = url
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = Array(saved.suffix(32))
            if let last = entries.last, !last.stage.finished { interrupted = last.stage }
        }
    }

    var report: String {
        let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"
        let sdk = Bundle.main.object(forInfoDictionaryKey:"DTSDKName") as? String ?? "?"
        let header = "Skydive · build \(build) · \(sdk)"
        let rows = entries.map { "+\($0.ms) ms  \($0.stage.rawValue)" }
        return ([header] + rows).joined(separator:"\n")
    }

    func begin(_ first: Stage) {
        origin = ProcessInfo.processInfo.systemUptime
        interrupted = nil
        entries.removeAll()
        mark(first)
    }

    func mark(_ stage: Stage) {
        if entries.last?.stage == stage { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - origin)
        entries.append(Entry(stage:stage,ms:Int(elapsed*1000)))
        if entries.count > 32 { entries.removeFirst(entries.count - 32) }
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(entries).write(to:file,options:.atomic)
            writeFailed = false
        } catch { writeFailed = true }
    }

    func clear() {
        do {
            if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            entries.removeAll()
            interrupted = nil
            writeFailed = false
        } catch { writeFailed = true }
    }
}
