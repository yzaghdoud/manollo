import Foundation

/// Maakt gesproken tekst leesbaar met vaste regels: "eh" en haperingen weg, verder niets. Namen, getallen en datums blijven zoals ze zijn.
public enum Dicteertekst {
    private static let vulsel: Set<String> = ["eh", "ehh", "ehm", "eeh", "eehm", "uh", "uhh", "uhm", "euh", "euhm", "hm", "hmm", "mmm"]
    /// Woorden die in gewoon Nederlands of Engels twee keer achter elkaar mogen staan.
    private static let dubbel: Set<String> = ["dat", "die", "je", "ze", "we", "haar", "had", "hadden", "zijn", "is", "was", "waren", "heel", "hele", "erg", "zeer", "veel", "zo", "ver", "lang", "snel", "nooit", "altijd", "echt", "ja", "nee", "goed", "toe", "door", "in", "op", "om", "over", "aan", "uit",
        "that", "very", "really", "so", "much", "no", "yes", "bye", "blah", "bla", "enzovoort", "langzaam", "zacht", "stil", "rustig", "groot", "grote", "klein", "kleine", "mooi", "mooie"]
    private static let tel: Set<String> = ["nul", "een", "één", "twee", "drie", "vier", "vijf", "zes", "zeven", "acht", "negen", "tien", "elf", "twaalf", "dertien", "veertien", "twintig", "dertig", "veertig", "vijftig", "zestig", "zeventig", "tachtig", "negentig", "honderd", "duizend", "miljoen", "miljard", "half", "halve", "komma", "punt", "procent",
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "hundred", "thousand"]

    public static func schoon(_ tekst: String) -> String {
        let uit = tekst.components(separatedBy: "\n").map(regel).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // Laatste controle: raakt er ondanks alles een cijfer kwijt, dan telt de tekst zoals hij werd gezegd.
        return cijfers(uit) == cijfers(tekst) ? uit : tekst.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func cijfers(_ s: String) -> String { String(s.filter(\.isNumber)) }
    static func kaal(_ s: Substring) -> String { s.trimmingCharacters(in: .punctuationCharacters.union(.symbols)).lowercased() }
    static func kaal(_ s: String) -> String { kaal(s[...]) }
    private static func staart(_ s: String) -> String { String(s.reversed().prefix { ".,?!;:…".contains($0) }.reversed()) }
    private static func sluit(_ s: String) -> Bool { s.last.map { ".?!…".contains($0) } ?? false }
    private static func klein(_ s: String) -> Bool { s.contains(where: \.isLetter) && !s.contains { $0.isUppercase || $0.isNumber } }
    private static func groot(_ s: String) -> String { guard let i = s.firstIndex(where: \.isLetter) else { return s }; return s[..<i] + s[i].uppercased() + s[s.index(after: i)...] }

    private static func regel(_ r: String) -> String {
        var w = r.split(whereSeparator: \.isWhitespace).map(String.init)
        // 1. Vulwoorden. Hun punt gaat naar het woord ervoor, hun hoofdletter naar het woord erna.
        var i = 0
        while i < w.count {
            guard vulsel.contains(kaal(w[i])), w[i].filter(\.isUppercase).count < 2 else { i += 1; continue }
            let weg = w.remove(at: i), eind = staart(weg).filter { ".?!".contains($0) }
            if !eind.isEmpty, i > 0, !sluit(w[i - 1]) { while let l = w[i - 1].last, ",;:".contains(l) { w[i - 1].removeLast() }; w[i - 1] += eind.prefix(1) }
            if i < w.count, i == 0 || sluit(w[i - 1]) { w[i] = groot(w[i]) }
        }
        // 2. Afgebroken woorden: "pro- project". Een samentrekking als "in- en uitgang" blijft.
        i = 0
        while i + 1 < w.count {
            let a = w[i], b = kaal(w[i + 1]), k = kaal(a)
            if a.hasSuffix("-"), !k.isEmpty, b.count > k.count, b.hasPrefix(k), !tel.contains(k), !k.contains(where: \.isNumber), !tel.contains(where: { b.hasPrefix($0) && $0.count > 3 }) {
                w.remove(at: i); if i == 0 || sluit(w[i - 1]) { w[i] = groot(w[i]) }
            } else { i += 1 }
        }
        // 3. Haperingen: dezelfde een tot vier woorden direct achter elkaar.
        i = 0
        while i < w.count {
            var raak = false
            for n in stride(from: min(4, (w.count - i) / 2), to: 0, by: -1) where hapert(w, i, n) {
                // De eerste keer blijft staan, met de leestekens van de tweede.
                let eind = staart(w[i + n * 2 - 1]); var l = w[i + n - 1]; l.removeLast(staart(l).count); w[i + n - 1] = l + eind
                w.removeSubrange(i + n..<i + n * 2); raak = true; break
            }
            if !raak { i += 1 }
        }
        return w.joined(separator: " ")
    }
    private static func hapert(_ w: [String], _ i: Int, _ n: Int) -> Bool {
        let a = w[i..<i + n], b = w[i + n..<i + n * 2], ka = a.map(kaal), kb = b.map(kaal)
        guard ka == kb, ka.allSatisfy({ !$0.isEmpty }) else { return false }
        // Over een punt heen is het geen hapering. Een komma mag: "ik, ik wil".
        guard !a.contains(where: { $0.contains { ".?!;:…\"()".contains($0) } }), !b.dropLast().contains(where: { $0.contains { ".?!;:…\"()".contains($0) } }) else { return false }
        // Getallen en namen kunnen echt twee keer gezegd zijn.
        for (k, x) in Array(a + b).enumerated() {
            let begin = k == 0 && (i == 0 || sluit(w[i - 1]))
            guard klein(begin ? String(x.prefix(1)).lowercased() + x.dropFirst() : x), !tel.contains(kaal(x)) else { return false }
        }
        return n > 1 ? !(Set(ka).count == 1) : !dubbel.contains(ka[0])
    }
}
