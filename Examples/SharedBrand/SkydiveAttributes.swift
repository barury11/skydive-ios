import ActivityKit

struct SkydiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: Phase = .ready
        var levels = [Int](repeating:0,count:5)
        var turns = 0
        var issue: ControlIssue?
        var title: String { issue?.title ?? phase.title }
        var sharingActive: Bool { phase.sharingActive }
        var feedbackNote: SessionNote? {
            if case .feedback(let note) = phase { return note }
            return nil
        }
    }

    enum Phase: Codable, Hashable {
        case ready, sharing, paused, feedback(SessionNote)

        var title: String {
            switch self {
            case .ready: "Łączę…"
            case .sharing: "Słucham"
            case .paused: "Pauza"
            case .feedback(let note):
                switch note.kind {
                case .reply: "Odpowiedź"
                case .done: "Gotowe"
                case .progress: "Pracuję…"
                case .help: "Potrzebuję pomocy"
                }
            }
        }

        var sharingActive: Bool {
            switch self {
            case .sharing, .feedback: true
            default: false
            }
        }
    }
}
