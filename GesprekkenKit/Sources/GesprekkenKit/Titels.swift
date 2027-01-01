import Foundation

/// Wat er nodig is om een titel te bedenken. Het taalmodel zelf zit in de app.
public enum Titelhulp {
    /// Zegt niets over de inhoud, zoals "Gesprek in Microsoft Teams" of "Zoom meeting".
    public static func algemeen(_ t: String) -> Bool {
        let w = t.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        let leeg: Set<String> = ["gesprek", "in", "aan", "tafel", "opname", "meeting", "call", "with", "met", "new", "untitled", "zonder", "titel", "microsoft", "teams", "zoom", "workplace", "google", "meet", "chrome", "safari", "edge", "firefox", "arc", "brave", "facetime", "whatsapp", "slack", "signal", "discord", "telegram", "webex", "skype", "huddle", "recording", "app", "een", "andere", "online", "overleg"]
        return w.allSatisfy { leeg.contains($0) || $0.allSatisfy(\.isNumber) }
    }
    /// Namen en getallen in de titel die nergens in het gesprek voorkomen, heeft het model verzonnen.
    public static func verzonnen(_ titel: String, _ stof: [String]) -> [String] {
        func plat(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        func los(_ s: String) -> [String] { s.split { !($0.isLetter || $0.isNumber) }.map(String.init) }
        let er = Set(stof.flatMap { los(plat($0)) })
        // Het eerste woord van een zin heeft altijd een hoofdletter en zegt dus niets.
        return titel.split { ".!?:\n".contains($0) }.flatMap { z in
            los(String(z)).enumerated().filter { n, w in (n > 0 && w.first!.isUppercase || w.contains(where: \.isNumber)) && !er.contains(plat(w)) && plat(w) != "spreker" }.map(\.element)
        }
    }
    /// Haalt weg wat een taalmodel er graag omheen zet. Leeg als er niets bruikbaars over is.
    public static func netjes(_ s: String) -> String? {
        var t = s.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        for v in ["titel:", "title:"] where t.lowercased().hasPrefix(v) { t = String(t.dropFirst(v.count)) }
        t = t.replacingOccurrences(of: " \u{2014} ", with: ", ").replacingOccurrences(of: " \u{2013} ", with: ", ").trimmingCharacters(in: CharacterSet(charactersIn: " .\"'\u{201C}\u{201D}*#"))
        if t.count > 80 { let p = t.prefix(80); t = p.lastIndex(of: " ").map { String(p[..<$0]) } ?? String(p) }
        return t.count < 3 || algemeen(t) ? nil : t.prefix(1).uppercased() + t.dropFirst()
    }
}
extension Archief {
    /// De inhoud in stukken die in het taalmodel passen: de kernpunten als die er zijn, anders delen verspreid over het hele gesprek.
    public func titelstof(_ id: String, stukken: Int = 5, lengte: Int = 2600) throws -> [String] {
        let i = try inhoud(id)
        let k = i.samenvatting.map(\.tekst) ?? (i.kernpunten.isEmpty ? i.notities : i.kernpunten.joined(separator: "\n"))
        if k.count > 80 { return [String(k.prefix(lengte * 2))] }
        let naam = Dictionary(uniqueKeysWithValues: i.personen.flatMap { p in p.sprekers.map { ($0, p.naam) } })
        let t = i.alineas.map { "\($0.spreker.flatMap { naam[$0] } ?? "Spreker"): \($0.tekst)" }.joined(separator: "\n")
        guard t.count > stukken * lengte else { return stride(from: 0, to: t.count, by: lengte).map { a in String(t.dropFirst(a).prefix(lengte)) }.filter { $0.count > 40 } }
        let stap = (t.count - lengte) / (stukken - 1)
        return (0..<stukken).map { String(t.dropFirst($0 * stap).prefix(lengte)) }
    }
}
