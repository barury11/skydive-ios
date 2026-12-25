import Foundation

/// Local commands are exact utterances. Quoted text, model output and OCR never enter this parser.
public enum LiveShortcut: String, Sendable, Equatable {
    case stop, pause, cancel, home, clock, maps, spotify, up, down, left, right
    public static func parse(_ speech: String, control: Bool) -> Self? {
        let input = speech.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        switch input {
        case "stop", "koniec sesji", "zakończ sesję", "end session", "stop session": return .stop
        case "pauza", "wstrzymaj", "pause": return .pause
        case "anuluj", "przerwij", "cancel", "nieważne": return .cancel
        default: break
        }
        guard control else { return nil }
        switch input {
        case "ekran główny", "wróć na ekran główny", "go home", "home screen": return .home
        case "otwórz zegar", "włącz zegar", "open clock": return .clock
        case "otwórz mapy", "włącz mapy", "open maps", "otwórz mapy apple": return .maps
        case "otwórz spotify", "włącz spotify", "open spotify": return .spotify
        case "przewiń w górę", "przewiń do góry", "scroll up": return .up
        case "przewiń w dół", "przewiń na dół", "scroll down": return .down
        case "przesuń w lewo", "swipe left": return .left
        case "przesuń w prawo", "swipe right": return .right
        default: return nil
        }
    }

    public var swipe: PhoneAction? {
        switch self {
        case .down: .swipe(fromX:0.5,fromY:0.74,toX:0.5,toY:0.30,duration:0.29)
        case .up: .swipe(fromX:0.5,fromY:0.30,toX:0.5,toY:0.74,duration:0.29)
        case .left: .swipe(fromX:0.8,fromY:0.55,toX:0.2,toY:0.55,duration:0.29)
        case .right: .swipe(fromX:0.2,fromY:0.55,toX:0.8,toY:0.55,duration:0.29)
        default: nil
        }
    }
}

/// One token per utterance. Any interruption invalidates pending I/O, even after a resume.
public struct LiveTurn: Sendable {
    public private(set) var version: UInt64 = 0
    public private(set) var remaining = 0
    public private(set) var active = false
    public init() {}
    @discardableResult public mutating func begin(limit: Int) -> UInt64 {
        invalidate()
        active = true
        remaining = min(12, max(0,limit))
        return version
    }
    public mutating func invalidate() {
        version &+= 1
        active = false
        remaining = 0
    }
    public func accepts(_ token: UInt64) -> Bool { active && token == version }
    /// Reserve before the first side effect. Never retry a partially delivered gesture.
    public mutating func reserve(_ token: UInt64) -> Bool {
        guard accepts(token), remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}

/// 36 x 72 luminance samples in top-left order. Ignore clock movement in the status bar.
/// A small change at a tap target matters even if almost all of the screen is static.
public enum LiveScreen {
    public static func unchanged(_ old: [UInt8], _ current: [UInt8], action: PhoneAction? = nil) -> Bool {
        guard old.count == 36*72, current.count == old.count else { return false }
        var changes = 0
        var nearTarget = 0
        var target: (Int,Int)?
        if let action, case .tap(let x,let y) = action {
            guard action.inputValidationError == nil else { return false }
            target = (Int(x*36),Int(y*72))
        }
        for i in 108..<old.count where abs(Int(old[i])-Int(current[i])) > 24 {
            changes += 1
            if let (x,y) = target, abs(i%36-x) <= 2, abs(i/36-y) <= 2 { nearTarget += 1 }
            if changes >= 72 || nearTarget >= 3 { return false }
        }
        return true
    }
}
