import AppIntents

// LiveActivityIntent runs in the app process. It may stop an existing session, never start one.
@MainActor enum LiveControls {
    static var stop: (() -> Void)?
    static var cancel: (() -> Void)?
}

struct EndPhoneSession: LiveActivityIntent {
    static let title: LocalizedStringResource = "Zakończ sesję"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult {
        LiveControls.stop?()
        return .result()
    }
}

struct InterruptPhoneTurn: LiveActivityIntent {
    static let title: LocalizedStringResource = "Przerwij odpowiedź lub działanie"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult {
        LiveControls.cancel?()
        return .result()
    }
}
