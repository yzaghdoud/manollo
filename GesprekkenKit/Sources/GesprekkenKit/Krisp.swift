import Foundation

/// Van de antwoorden van Krisp naar een `Pakket`. Alleen omzetten, geen netwerk, zodat het te testen is.
public enum Krisp {
    public typealias JSON = [String: Any]

    /// "**Naam | 00:03**" met daaronder tekst; ook "**Naam | 01:02:03**" en "**00:00:01**" zonder naam.
    public static func transcript(_ t: String) -> [Pakket.Alinea] {
        let kop = #/^\*\*(?:(.*?)\s*\|\s*)?(\d{1,2}(?::\d{2}){1,2})\*\*(?:\s*\{\x23[^}]*\})?\s*$/#
        var uit: [Pakket.Alinea] = []
        for r in t.components(separatedBy: .newlines) {
            if let m = r.wholeMatch(of: kop) {
                let s = m.2.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
                uit.append(.init(start: s, spreker: m.1.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "", tekst: ""))
            } else if !uit.isEmpty {
                uit[uit.count - 1].tekst += (uit[uit.count - 1].tekst.isEmpty ? "" : "\n") + r
            }
        }
        for i in uit.indices { uit[i].tekst = uit[i].tekst.trimmingCharacters(in: .whitespacesAndNewlines) }
        return uit.filter { !$0.tekst.isEmpty }
    }

    public static func datum(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions.insert(.withFractionalSeconds); return f.date(from: s)
    }

    /// "Naam to iets doen. " wordt "Iets doen." als de naam de eigenaar is.
    public static func actietitel(_ t: String, eigenaar: String?) -> String {
        var s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if let e = eigenaar, !e.isEmpty, s.hasPrefix(e + " to ") { s = String(s.dropFirst(e.count + 4)) }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// Een rij uit search_meetings.
    public static func pakket(_ m: JSON) -> Pakket? {
        guard let id = m["meeting_id"] as? String, Postvak.veilig(id), let start = datum(m["date"] as? String) else { return nil }
        let naam = (m["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var p = Pakket(bronId: id, titel: naam.isEmpty ? "Zonder titel" : naam, start: start, duur: (m["duration_seconds"] as? NSNumber)?.doubleValue ?? 0)
        p.einde = datum(m["end_time"] as? String)
        p.url = m["url"] as? String
        p.eigenaar = m["owner"] as? String
        p.aanwezigen = m["attendees"] as? [String] ?? []
        p.tags = (m["tags"] as? [Any] ?? []).compactMap(naamVan)
        if let n = m["meeting_notes"] as? JSON { vul(&p, n) }
        return p
    }

    /// Een document uit get_multiple_documents eroverheen leggen.
    public static func vul(_ p: inout Pakket, _ d: JSON) {
        if let n = d["notes"] as? String, !n.isEmpty { p.notities = n }
        if let n = d["agenda"] as? String, !n.isEmpty { p.eigenNotities = n }
        if let k = d["key_points"] as? [Any] {
            let s = k.compactMap { ($0 as? String) ?? naamVan($0) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if !s.isEmpty { p.kernpunten = s }
        }
        if let a = d["action_items"] as? [JSON], !a.isEmpty {
            p.acties = a.compactMap { x in
                guard let t = (x["title"] ?? x["text"] ?? x["name"]) as? String, !t.isEmpty else { return nil }
                let wie = (x["assignee"] as? String) ?? (x["assignee"] as? JSON).flatMap(naamVan)
                return .init(id: (x["id"] ?? x["action_item_id"]) as? String, titel: actietitel(t, eigenaar: wie), eigenaar: wie, klaar: x["completed"] as? Bool ?? false)
            }
        }
        let t = (d["tags"] as? [Any] ?? []).compactMap(naamVan)
        if !t.isEmpty { p.tags = t }
        if let t = d["transcript"] as? String { p.alineas = transcript(t) }
    }

    private static func naamVan(_ x: Any) -> String? {
        if let s = x as? String { return s }
        let d = x as? JSON
        return (d?["name"] ?? d?["title"]) as? String
    }

    /// Krisp kapt antwoorden af boven 120.000 tekens. Ook een transcript dat ruim voor het einde stopt is verdacht.
    public static func lijktAfgekapt(_ tekst: String, alineas: [Pakket.Alinea], duur: Double) -> Bool {
        let staart = tekst.suffix(600).lowercased()
        if staart.contains("character"), ["dropped", "truncat", "omitted", "cut"].contains(where: staart.contains) { return true }
        return tekst.count > 110_000 && (alineas.last?.start ?? 0) < duur * 0.9
    }
}
