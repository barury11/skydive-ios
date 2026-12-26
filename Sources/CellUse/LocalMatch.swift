import Foundation

/// A language model can suggest a different label than the one the user described.
/// Only a unique, independently supported match qualifies for automatic tapping.
public enum LocalMatch: Equatable, Sendable {
    case backed(Int)
    case ambiguous
    case unknown

    private static let ignore: Set<String> = [
        "chce","chcialbym","chcialabym","moglbym","prosze","ustaw","ustawic","ustawienia","opcje","opcja",
        "zmiany","zmienic","zmien","przycisk","wejsc","otworzyc","przejdz","gdzie","moge","powinienem",
        "aby","zeby","dostac","menu","wybierz","ekranie","tego","telefonie","aplikacji","ktory","ktora",
        "wiecej","mniej","wlasciwy","najlepszy","wlaczyc","wylaczyc","dodac","moje","moich"
    ]

    private static func words(_ input:String) -> Set<String> {
        let cleaned = input.lowercased().folding(options:.diacriticInsensitive,locale:Locale(identifier:"pl_PL"))
            .replacingOccurrences(of:"ł",with:"l")
        return Set(cleaned.split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    private static func related(_ lhs:String, _ rhs:String) -> Bool {
        if lhs == rhs { return true }
        let shorter = min(lhs.count,rhs.count)
        guard shorter >= 5, abs(lhs.count-rhs.count) <= 3 else { return false }
        // Terminal inflection, e.g. "jasności" / "jasność", "ekranu" / "ekran".
        let common = zip(lhs,rhs).prefix(while:{ $0.0 == $0.1 }).count
        return common >= 5 && common >= shorter-1
    }

    public static func evaluate(_ goal:String, labels:[String]) -> LocalMatch {
        let terms = words(goal).subtracting(ignore).filter { $0.count >= 4 }
        guard !terms.isEmpty, !labels.isEmpty else { return .unknown }
        let scores = labels.map { title -> Int in
            let tokens = words(title)
            return terms.reduce(0) { count,term in
                count + (tokens.contains(where:{ related(term,$0) }) ? 1 : 0)
            }
        }
        guard let best = scores.max(), best > 0 else { return .unknown }
        let matches = scores.indices.filter { scores[$0] == best }
        guard matches.count == 1, let winner = matches.first else { return .ambiguous }
        // Don't act on one incidental word in a longer description.
        return best * 2 >= terms.count ? .backed(winner) : .unknown
    }
}
