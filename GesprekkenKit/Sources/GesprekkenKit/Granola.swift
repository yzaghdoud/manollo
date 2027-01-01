import Foundation

/// Van de antwoorden van Granola naar een `Pakket`. Granola geeft XML of JSON, afhankelijk van de opdracht; beide worden gelezen.
public enum Granola {
    public typealias JSON = [String: Any]
    public struct Transcriptdeel: Sendable, Equatable { public var tekst: String; public var verder: Int?; public var reden: String? }
    public struct Zoekblad: Sendable { public var pakketten: [Pakket]; public var verder: String?; public var aantal: Int? }

    // MARK: Zoeken

    /// Een bladzijde uit search_meetings, met waar de volgende begint.
    public static func zoekblad(_ blokken: [String]) -> Zoekblad {
        var z = Zoekblad(pakketten: [], verder: nil, aantal: nil)
        for b in blokken {
            if let j = json(b) {
                z.pakketten += zoek(j, "meetings").flatMap { $0 as? [JSON] }?.compactMap(pakket) ?? []
                if let c = zoek(j, "next_cursor") as? String, !c.isEmpty { z.verder = c }
                if let n = zoek(j, "count") as? NSNumber { z.aantal = n.intValue }
                continue
            }
            // Buiten de gesprekken zelf: in een samenvatting kan iets staan dat op een opdracht lijkt.
            let kaal = b.replacing(#/(?s)<upcoming_meetings\b.*?</upcoming_meetings>/#, with: "")
            let om = kaal.replacing(#/(?s)<meeting\s.*?(?:</meeting>|/>)/#, with: "")
            z.pakketten += gesprekken(kaal).compactMap(pakket)
            if let m = om.firstMatch(of: #/<pagination\b([^>]*)>/#), let c = kenmerken(String(m.1))["next_cursor"], !c.isEmpty { z.verder = c }
            if let m = om.firstMatch(of: #/<meetings_data\b([^>]*)>/#), let n = kenmerken(String(m.1))["count"].flatMap({ Int($0) }) { z.aantal = n }
        }
        return z
    }

    // MARK: Gesprekken

    /// Alle gesprekken uit get_meetings: kenmerken, deelnemers, eigen notities en samenvatting.
    public static func gesprekken(_ t: String) -> [JSON] {
        t.matches(of: #/(?s)<meeting\s((?:[^>"]|"[^"]*")*?)(?:/>|>(.*?)</meeting>)/#).map { m in
            var d: JSON = kenmerken(String(m.1)); let lijf = m.2.map(String.init) ?? ""
            for n in ["title", "known_participants", "private_notes", "summary", "folders", "url"] { if d[n] == nil, let x = deel(n, lijf) { d[n] = x } }
            return d
        }
    }
    public static func documenten(_ blokken: [String]) -> [Pakket] {
        blokken.flatMap { b -> [Pakket] in
            if let j = json(b) { return (zoek(j, "meetings") as? [JSON] ?? []).compactMap(pakket) }
            return gesprekken(b).compactMap(pakket)
        }
    }

    public static func pakket(_ d: JSON) -> Pakket? {
        func s(_ n: String...) -> String? { for k in n { if let t = d[k] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return t.trimmingCharacters(in: .whitespacesAndNewlines) } }; return nil }
        // Een afspraak die nog moet komen heeft nog niets te lezen.
        guard let id = s("id", "meeting_id"), !id.hasPrefix("evt_"), Postvak.veilig(id.replacingOccurrences(of: "_", with: "-")), let start = datum(s("meeting_at", "date", "start", "start_time", "created_at")) else { return nil }
        var p = Pakket(bronId: id.replacingOccurrences(of: "_", with: "-"), titel: s("title", "name") ?? "Zonder titel", start: start, duur: 0); p.bron = "granola"
        p.einde = datum(s("ended_at", "end", "end_time")); if let e = p.einde, e > start { p.duur = e.timeIntervalSince(start) }
        p.url = s("url", "note_url", "link")
        let wie = deelnemers(s("known_participants", "participants", "attendees") ?? "")
        p.aanwezigen = wie.map(\.naam); p.eigenaar = wie.first(where: \.maker)?.naam
        p.notities = s("summary", "ai_summary", "summary_markdown") ?? ""
        p.eigenNotities = s("private_notes", "notes") ?? ""
        p.mappen = (s("folders", "folder") ?? "").split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("<") }.map { .init(id: "granola:" + $0, naam: $0) }
        return p
    }

    /// "Jan Jansen (note creator) from Bedrijf <jan@bedrijf.nl>, Karin <karin@…>"
    static func deelnemers(_ t: String) -> [(naam: String, maker: Bool)] {
        var uit: [(String, Bool)] = []
        for deel in t.replacingOccurrences(of: "\n", with: ",").split(separator: ",") {
            let maker = deel.contains("(note creator)")
            var n = deel.replacing("(note creator)", with: "").replacing(#/<[^>]*>/#, with: "")
            if let r = n.range(of: " from ") { n = n[..<r.lowerBound] }
            let naam = n.trimmingCharacters(in: .whitespaces)
            if !naam.isEmpty, !uit.contains(where: { $0.0 == naam }) { uit.append((naam, maker)) }
        }
        return uit.map { (naam: $0.0, maker: $0.1) }
    }

    // MARK: Transcript

    /// Een deel van get_meeting_transcript. Zonder transcript staat er een reden.
    public static func transcriptdeel(_ blokken: [String]) -> Transcriptdeel? {
        for b in blokken {
            guard let j = json(b) else { continue }
            let d = (zoek(j, "meetings") as? [JSON])?.first ?? j
            if let t = d["transcript"] as? String { return .init(tekst: t, verder: (d["next_offset"] as? NSNumber)?.intValue, reden: nil) }
            if let r = (d["transcript_unavailable"] ?? d["error"]) as? String { return .init(tekst: "", verder: nil, reden: r) }
            if let r = (d["transcript_unavailable"] as? JSON)?["reason"] as? String { return .init(tekst: "", verder: nil, reden: r) }
        }
        return nil
    }

    /// "[14:03:21] Naam: tekst", ook zonder tijd. Regels zonder naam horen bij de vorige spreker.
    public static func alineas(_ t: String, ik: String?) -> [Pakket.Alinea] {
        var uit: [Pakket.Alinea] = [], eerste: Double?, vorige = 0.0, dag = 0.0
        for r in t.components(separatedBy: .newlines) {
            let k = r.trimmingCharacters(in: .whitespaces); if k.isEmpty { continue }
            if let m = k.wholeMatch(of: #/(?:\[([^\]]*?(\d{1,2}):(\d{2})(?::(\d{2}))?[^\]]*)\]\s*)?([^:\[\]]{1,60}):(?:\s+(.*))?/#), m.1 != nil || label(String(m.5), ik: ik) != nil || uit.isEmpty {
                var s = vorige
                if let u = m.2, let n = m.3 {
                    s = Double(u)! * 3600 + Double(n)! * 60 + (m.4.flatMap { Double($0) } ?? 0) + dag
                    if let e = eerste { s -= e; if s < vorige - 43200 { dag += 86400; s += 86400 } } else { eerste = s; s = 0 }
                    s = max(s, vorige); vorige = s
                }
                let naam = String(m.5).trimmingCharacters(in: .whitespaces)
                uit.append(.init(start: s, spreker: label(naam, ik: ik) ?? naam, tekst: m.6.map(String.init) ?? ""))
            } else if uit.isEmpty { uit.append(.init(start: 0, spreker: "", tekst: k)) }
            else { uit[uit.count - 1].tekst += (uit[uit.count - 1].tekst.isEmpty ? "" : "\n") + k }
        }
        return uit.filter { !$0.tekst.isEmpty }
    }
    /// Granola kent vaak alleen "ik" en "de anderen".
    static func label(_ n: String, ik: String?) -> String? {
        let l = n.lowercased()
        if ["me", "microphone", "mic"].contains(l) { return ik ?? "Ik" }
        if ["them", "system audio", "system", "speaker"].contains(l) { return "Anderen" }
        if let m = l.wholeMatch(of: #/speaker ([a-z])/#), let c = m.1.unicodeScalars.first { return "Speaker \(c.value - 96)" }
        return l.wholeMatch(of: #/speaker \d+/#) != nil ? n : nil
    }

    // MARK: Hulp

    static func json(_ t: String) -> JSON? { (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? JSON }
    private static func zoek(_ d: JSON, _ n: String) -> Any? { d[n] ?? (d["pagination"] as? JSON)?[n] ?? (d["data"] as? JSON)?[n] }
    static func kenmerken(_ t: String) -> [String: String] { Dictionary(t.matches(of: #/([A-Za-z_][\w-]*)="([^"]*)"/#).map { (String($0.1), ontsnap(String($0.2))) }, uniquingKeysWith: { a, _ in a }) }
    static func deel(_ n: String, _ t: String) -> String? {
        guard let a = t.range(of: "<\(n)(\\s[^>]*)?>", options: .regularExpression), let e = t.range(of: "</\(n)>", options: .backwards), e.lowerBound >= a.upperBound else { return nil }
        return ontsnap(String(t[a.upperBound..<e.lowerBound])).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func ontsnap(_ t: String) -> String {
        t.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }
    static func datum(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if let d = Krisp.datum(s) { return d }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for v in ["MMM d, yyyy h:mm a zzz", "MMM d, yyyy h:mm a", "MMM d, yyyy, h:mm a", "MMM d, yyyy HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ", "yyyy-MM-dd HH:mm:ss ZZZZZ", "yyyy-MM-dd HH:mm", "MMM d, yyyy", "yyyy-MM-dd"] { f.dateFormat = v; if let d = f.date(from: s) { return d } }
        return nil
    }
}
