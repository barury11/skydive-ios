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
        case "otwórz zegar", "otwórz zegara", "otwórz aplikację zegar", "włącz zegar", "uruchom zegar", "open clock": return .clock
        case "otwórz mapy", "włącz mapy", "uruchom mapy", "open maps", "otwórz mapy apple": return .maps
        case "otwórz spotify", "włącz spotify", "uruchom spotify", "otwórz aplikację spotify", "open spotify": return .spotify
        case "przewiń w górę", "przewiń do góry", "przewiń wyżej", "scroll up": return .up
        case "przewiń w dół", "przewiń na dół", "przewiń niżej", "scroll down": return .down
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
    public static let actionCeiling = 24
    public static let refreshCeiling = 2
    public enum Review: Equatable, Sendable { case deliver, refresh, stop }

    public private(set) var version: UInt64 = 0
    public private(set) var remaining = 0
    public private(set) var active = false
    public private(set) var refreshes = 0
    public init() {}

    @discardableResult public mutating func begin(control: Bool, watching: Bool = false) -> UInt64 {
        invalidate()
        active = true
        remaining = control && !watching ? Self.actionCeiling : 0
        return version
    }

    public mutating func invalidate() {
        version &+= 1
        active = false
        remaining = 0
        refreshes = 0
    }

    public func accepts(_ token: UInt64) -> Bool { active && token == version }

    /// Review only unsent proposals. A refresh never repeats a delivered command
    /// and never replenishes the gesture budget.
    public mutating func review(_ token: UInt64, action: PhoneAction, proposed: [UInt8],
                                latest: [UInt8], age: TimeInterval) -> Review {
        guard accepts(token), remaining > 0, action.inputValidationError == nil,
              age.isFinite, age >= 0, proposed.count == LiveScreen.count,
              latest.count == LiveScreen.count else { return .stop }
        // The caller supplies a new frame at most 600 ms old, never just a
        // timestamp. A slow model can still act if the layout barely changed.
        if age < 30 && LiveScreen.unchanged(proposed, latest, action:action, strict:age >= 12) { return .deliver }
        guard refreshes < Self.refreshCeiling else { return .stop }
        refreshes += 1
        return .refresh
    }

    /// Reserve before the first side effect. Never retry a partially delivered gesture.
    public mutating func reserve(_ token: UInt64) -> Bool {
        guard accepts(token), remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}

/// Samples are in screenshot order. Keep the action target and the overall
/// layout as separate checks so an animated card needn't block a distant tap.
public enum LiveScreen {
    public static let width = 36
    public static let height = 72
    public static let count = width * height

    // Watching uses its own sensitivity. A change worth reporting to a user
    // need not invalidate an action on a separate part of the screen.
    public static func changedForObservation(_ old: [UInt8], _ current: [UInt8]) -> Bool {
        guard old.count == count, current.count == count else { return false }
        var changes = 0
        for i in (3*width)..<count where abs(Int(old[i])-Int(current[i])) > 24 {
            changes += 1
            if changes >= 72 { return true }
        }
        return false
    }

    public static func unchanged(_ old: [UInt8], _ current: [UInt8], action: PhoneAction? = nil,
                                 strict: Bool = false) -> Bool {
        guard old.count == count, current.count == count else { return false }
        var target: (Int,Int)?
        var typing = false
        if let action {
            guard action.inputValidationError == nil else { return false }
            switch action {
            case let .tap(x,y), let .swipe(x,y,_,_,_):
                target = (Int(x*Double(width)),Int(y*Double(height)))
            case .typeText:
                guard !strict else { return false }
                typing = true
            default: return false
            }
        }
        var changes = 0, central = 0, nearby = 0
        var left = width, right = 0, top = height, bottom = 0
        // Count occupied 6x6 tiles to distinguish scattered layout motion from
        // an isolated thumbnail. Ignore status icons, but never a tap target.
        var tiles = [UInt8](repeating:0,count:72)
        var movingTiles = 0
        for i in 0..<count {
            let delta = abs(Int(old[i])-Int(current[i]))
            if delta <= 24 { continue }
            let x = i % width, y = i / width
            if let (tx,ty) = target {
                let distance = max(abs(x-tx),abs(y-ty))
                if distance <= 1 { central += 1 }
                if distance <= 2 { nearby += 1 }
                if central >= 2 || nearby >= 5 || (strict && central > 0) { return false }
            }
            if y < 3 { continue }
            changes += 1
            // There is no reliable on-screen focus coordinate for a text field.
            if (typing || strict) && changes >= 36 { return false }
            if changes > 360 { return false }
            left = min(left,x)
            right = max(right,x)
            top = min(top,y)
            bottom = max(bottom,y)
            let tile = (y/6)*6 + x/6
            tiles[tile] += 1
            if tiles[tile] == 4 { movingTiles += 1 }
        }
        if changes < 72 { return true }
        let spanX = right-left+1, spanY = bottom-top+1
        // A wide banner, a whole-screen transition or a shifted list requires
        // a fresh decision. Compact changes outside the target can be ignored.
        if spanX >= 31 && spanY <= 10 {
            guard let (_,y) = target else { return false }
            return y < top-3 || y > bottom+3
        }
        if spanX <= 18 && spanY <= 18 { return true }
        if movingTiles >= 14 { return false }
        if changes <= 132 && movingTiles <= 9 { return true }
        return spanX <= 23 && spanY <= 26
    }

    public static func sameGesture(_ a: PhoneAction, _ b: PhoneAction) -> Bool {
        if case let .tap(x,y) = a, case let .tap(u,v) = b {
            return abs(x-u) < 0.018 && abs(y-v) < 0.010
        }
        return a == b
    }
}
