import Foundation

/// Only user input enters this parser. Screen text and generated answers are never commands.
public enum LocalCommand: Equatable, Sendable {
    case shortcut(LiveShortcut)
    case launch(String)
    case tap(String)
    case choose(String)
    case read
    case ask(String)

    public var changesApp: Bool {
        switch self {
        case .shortcut(.home), .shortcut(.clock), .shortcut(.maps), .shortcut(.spotify), .launch: true
        default: false
        }
    }

    public var needsControl: Bool {
        switch self {
        case .ask, .read: false
        default: true
        }
    }

    public static func parse(_ raw: String) -> [Self] {
        let input = raw.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !input.isEmpty, input.utf8.count <= 1200, !input.contains("\n") else { return [] }
        let split = input.replacingOccurrences(
            of: #"\s*,?\s+(?:a potem|potem|a następnie|następnie|później|i wtedy|then|i (?=kliknij |stuknij |przewiń |otwórz |wybierz |przeczytaj ))\s*"#,
            with:"\n",options:.regularExpression).components(separatedBy:"\n")
        guard split.count <= 6 else { return [] }
        var result = [Self]()
        for part in split {
            let item = part.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            if let short = LiveShortcut.parse(item,control:true) {
                guard ![.stop,.cancel,.pause].contains(short) else { return [] }
                result.append(.shortcut(short))
            } else if ["przeczytaj ekran","odczytaj ekran","czytaj ekran","co jest na ekranie","co widzisz","read screen"].contains(item) {
                result.append(.read)
            } else if let value = argument(item,["otwórz aplikację ","otwórz ","uruchom ","open ","launch "]) {
                result.append(.launch(value))
            } else if let value = argument(item,["kliknij w ","kliknij ","stuknij w ","stuknij ","dotknij ","naciśnij ","tap ","click "]) {
                result.append(.tap(value))
            } else if let value = argument(item,["wybierz opcję ","wybierz ","wejdź w ","przejdź do ","select "]) {
                result.append(.choose(value))
            } else {
                // A question cannot be followed by a generated or quoted command.
                return split.count == 1 ? [.ask(raw)] : []
            }
        }
        return result
    }

    private static func argument(_ item:String, _ verbs:[String]) -> String? {
        guard let verb = verbs.first(where:{ item.hasPrefix($0) }) else { return nil }
        let value = item.dropFirst(verb.count).trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        return value.isEmpty || value.count > 120 ? nil : value
    }
}

public struct ScreenLabel: Equatable, Sendable {
    public let text: String
    public let x, y: Double
    public init(text:String, x:Double, y:Double) { self.text = text; self.x = x; self.y = y }

    public static func key(_ value:String) -> String {
        value.lowercased().folding(options:.diacriticInsensitive,locale:Locale(identifier:"pl_PL"))
            .replacingOccurrences(of:"ł",with:"l").split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).joined(separator:" ")
    }

    public static func sensitive(_ value:String) -> Bool {
        let words = key(value).split(separator:" ")
        let blocked = ["hasl","passcode","password","pin","platn","zapla","zaplac","kup","purchase","buy","pay",
                       "subskry","zamow","przele","transfer","usun","kasuj","delete","erase","remove","wyczysc",
                       "wyslij","send","post","opublik","share","udostep","call","zadzwon","polacz","zezwol","allow",
                       "autoryz","approve","accept","akcept","potwier","confirm","zatwier","zgadz","agree","zalog","install",
                       "zainstal","reset","wylog","unlock","odblok","wallet","portfel","blik","biometr","otp","verify",
                       "subscribe","order","checkout","uninstall","przywroc","odrzuc","anuluj","cancel"]
        return words.contains { word in blocked.contains { word.hasPrefix($0) } } ||
            ["face id","touch id","sign in","log in","apple id","kod weryfikacyjny","verification code"].contains { key(value).contains($0) }
    }

    public static func privateScreen(_ labels: [Self]) -> Bool {
        // The Settings list can include a Face ID navigation row. It is still
        // ineligible for tapping, but does not itself constitute an auth prompt.
        let menuRows = ["face id i kod","touch id i kod","face id passcode","touch id passcode"]
        let text = labels.map { key($0.text) }.filter { !menuRows.contains($0) }.joined(separator:" ")
        return ["haslo","hasla","password","passcode","kod weryfikacyjny","verification code","one time code",
                "kod pin","wpisz kod","face id","touch id","apple pay","blik","numer karty","cvv","zezwolic","allow access"]
            .contains { text.contains($0) }
    }

    public var tappable: Bool {
        (0.03...0.97).contains(x) && (0.065...0.945).contains(y) && text.count <= 64 &&
            text.contains(where: \.isLetter) && !Self.sensitive(text)
    }

    public static func matching(_ name:String, in labels:[Self]) -> [Self] {
        let target = key(name)
        return labels.filter { !$0.text.isEmpty && key($0.text) == target }
    }

    public func verified(in labels:[Self]) -> Self? {
        guard tappable, !Self.privateScreen(labels) else { return nil }
        let matches = Self.matching(text,in:labels)
        guard matches.count == 1, let new = matches.first, new.tappable,
              abs(x-new.x) < 0.036, abs(y-new.y) < 0.018 else { return nil }
        return new
    }
}
