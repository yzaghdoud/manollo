import Foundation

/// Iemand in een gesprek. Sprekers met dezelfde naam zijn samen één persoon.
public struct Persoon: Identifiable, Hashable, Sendable {
    public let id: Int
    public let naam: String
    /// Heeft een echte naam, dus niet "Spreker 1".
    public let bekend: Bool
    /// Zelf een naam gekregen, anders dan die van Krisp.
    public let aangepast: Bool
    public let volgorde: Int
    public let sprekers: [Int]
    /// Hoeveel seconden iemand ongeveer aan het woord is.
    public let tijd: Double
    /// De langste stukken, om te horen wie het is.
    public let fragmenten: [Fragment]
    public struct Fragment: Hashable, Sendable { public let start: Double; public let eind: Double; public let tekst: String }
}

public enum Namen {
    /// Het nummer uit "Speaker 3", "Speaker_3" of "Spreker 3".
    static func nummer(_ s: String) -> Int? {
        let d = s.lowercased().replacingOccurrences(of: "_", with: " ").split(separator: " ")
        return d.count == 2 && (d[0] == "speaker" || d[0] == "spreker") ? Int(d[1]) : nil
    }
    public static func toon(_ naam: String) -> String { nummer(naam).map { "Spreker \($0)" } ?? naam }
    static func sleutel(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces) }

    /// Krisp schrijft in notities en acties "{{Speaker_1}}". Daar komt de naam van nu voor in de plaats.
    static func vul(_ tekst: String, _ namen: [String: String]) -> String {
        guard tekst.contains("{{") else { return tekst }
        return tekst.replacing(#/\{\{\s*([^{}]+?)\s*\}\}/#) { m in
            let s = String(m.1); return toon(namen[sleutel(s)] ?? s.replacingOccurrences(of: "_", with: " "))
        }
    }

    /// "femke.koekstra@gemeente.nl" wordt "Femke Koekstra".
    public static func uitAdres(_ s: String) -> String {
        guard let a = s.firstIndex(of: "@") else { return s.trimmingCharacters(in: .whitespaces) }
        return s[..<a].split { ".-_".contains($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func personen(_ sprekers: [Spreker], _ alineas: [Alinea], duur: Double) -> [Persoon] {
        var stuk: [Int: [Persoon.Fragment]] = [:], n = 0
        // Opeenvolgende alinea's van dezelfde spreker zijn één stuk.
        while n < alineas.count {
            var e = n + 1
            while e < alineas.count, alineas[e].spreker == alineas[n].spreker { e += 1 }
            if let s = alineas[n].spreker {
                let eind = e < alineas.count ? alineas[e].start : max(duur, alineas[n].start + 1)
                stuk[s, default: []].append(.init(start: alineas[n].start, eind: max(eind, alineas[n].start), tekst: alineas[n].tekst))
            }
            n = e
        }
        var volg: [String] = [], groep: [String: [Spreker]] = [:]
        for s in sprekers where stuk[s.id] != nil {
            let k = nummer(s.naam) == nil ? s.naam.lowercased() : "#\(s.id)"
            if groep[k] == nil { volg.append(k) }
            groep[k, default: []].append(s)
        }
        return volg.map { k in
            let g = groep[k]!, f = g.flatMap { stuk[$0.id]! }
            return Persoon(id: g[0].id, naam: toon(g[0].naam), bekend: nummer(g[0].naam) == nil, aangepast: g.contains { $0.naam != $0.label }, volgorde: g[0].volgorde, sprekers: g.map(\.id),
                           tijd: f.reduce(0) { $0 + $1.eind - $1.start },
                           fragmenten: f.sorted { $0.eind - $0.start > $1.eind - $1.start }.prefix(3).sorted { $0.start < $1.start })
        }
    }
}
