import Foundation

// The system may answer on any queue. Only the Boolean crosses back to the caller.
enum SpeechPermission {
    static func ask(_ request: @Sendable (@escaping @Sendable (Bool) -> Void) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            request { @Sendable granted in continuation.resume(returning: granted) }
        }
    }
}

// A single short-lived marker, even if the process exits before preferences flush.
// An interrupted start can also be a force quit. Never infer a crash from it.
struct SessionStartup {
    enum Stage: String {
        case microphone = "zgoda na mikrofon"
        case speech = "rozpoznawanie mowy"
        case account = "dostęp do modelu"
        case phone = "połączenie z iPhonem"
        case audio = "uruchamianie mikrofonu"
        case dictation = "uruchamianie dyktowania"
        case activity = "Live Activity"
        case voiceReady = "pierwsze sekundy z mikrofonem"
        case textReady = "pierwsze sekundy bez mikrofonu"
    }

    private let file: URL
    let interrupted: Stage?

    init(directory: URL = URL.cachesDirectory) {
        file = directory.appendingPathComponent("plan-session-start")
        interrupted = (try? String(contentsOf: file, encoding: .utf8)).flatMap(Stage.init(rawValue:))
    }

    func mark(_ stage: Stage) {
        try? Data(stage.rawValue.utf8).write(to: file, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}
