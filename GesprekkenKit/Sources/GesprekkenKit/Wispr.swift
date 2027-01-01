import Foundation
import CryptoKit
import SQLCipher

/// Wat Wispr Flow op deze Mac bewaart, en een overleg dat je daar als Markdown kopieert. Er wordt alleen gelezen.
public enum Wispr {
    public static let bestand = "flow.sqlite"
    public struct Vondst: Sendable { public var overleggen: [Pakket] = [], dictaten: [Dictaat] = [], woorden: [Woordregel] = []
        /// Wat er niet meekomt, met de reden.
        public var niet: [String] = []
        public init() {} }

    /// `map` is de map die de gebruiker zelf aanwees.
    public static func lees(_ map: URL) throws -> Vondst {
        let u = map.appendingPathComponent(bestand)
        guard FileManager.default.fileExists(atPath: u.path) else { throw Fout("In deze map staan geen gegevens van Wispr Flow.") }
        let db = try Vreemd(u); var v = Vondst()
        if db.heeft("Meetings") {
            let wat = db.kolommen("Meetings")
            guard wat.isSuperset(of: ["id", "title", "createdAt"]) else { throw Fout("Wispr Flow bewaart zijn overleggen anders dan deze versie kent.") }
            let taken = db.heeft("Todos") ? try db.rijen("SELECT id, meetingId, title, status FROM Todos WHERE coalesce(isDeleted, 0) = 0 ORDER BY sortOrder") : []
            let mappen = db.heeft("Folders") && db.heeft("FolderMeetings") ? try db.rijen("SELECT fm.meetingId, f.id, f.name FROM FolderMeetings fm JOIN Folders f ON f.id = fm.folderId") : []
            var kaal = 0; defer { if kaal > 0 { v.niet.append(kaal == 1 ? "1 overleg zonder notities en samenvatting" : "\(kaal) overleggen zonder notities en samenvatting") } }
            for r in try db.rijen("SELECT * FROM Meetings WHERE coalesce(isDeleted, 0) = 0 \(wat.contains("isTourDemo") ? "AND coalesce(isTourDemo, 0) = 0" : "")") {
                guard let start = datum(r["createdAt"]), case let id = r.tekst("id"), Postvak.veilig(id) else { continue }
                let titel = r.tekst("title").trimmingCharacters(in: .whitespacesAndNewlines)
                var p = Pakket(bronId: id, titel: titel.isEmpty ? "Zonder titel" : titel, start: start, duur: r.real("recordedMs") / 1000); p.bron = "wispr"
                p.einde = datum(r["endedAt"]); if p.duur <= 0, let e = p.einde, e > start { p.duur = min(e.timeIntervalSince(start), 86400) }
                p.eigenNotities = plat(r.tekst("notes")); p.notities = plat(r.tekst("summary")); p.aanwezigen = namen(r.tekst("participantNames"))
                p.acties = taken.filter { $0.tekst("meetingId") == id && !$0.tekst("title").isEmpty }.map { .init(id: $0.tekst("id"), titel: $0.tekst("title"), eigenaar: nil, klaar: ["done", "completed", "complete"].contains($0.tekst("status").lowercased())) }
                p.mappen = mappen.filter { $0.tekst("meetingId") == id }.map { .init(id: "wispr:" + $0.tekst("id"), naam: $0.tekst("name")) }
                p.meldingen = [zonderTranscript]
                if !(p.eigenNotities.isEmpty && p.notities.isEmpty && p.acties.isEmpty) { v.overleggen.append(p) } else { kaal += 1 }
            }
        }
        if db.heeft("History") {
            let wat = db.kolommen("History"), tekst = ["editedText", "formattedText", "asrText"].filter(wat.contains); var leeg = 0
            guard wat.contains("timestamp"), !tekst.isEmpty else { throw Fout("Wispr Flow bewaart zijn dictaten anders dan deze versie kent.") }
            for r in try db.rijen("SELECT * FROM History ORDER BY timestamp") {
                let t = tekst.map { r.tekst($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                guard let d = datum(r["timestamp"]), let mooi = t.first(where: { !$0.isEmpty }) else { leeg += 1; continue }
                v.dictaten.append(.init(id: kenmerk(d, mooi), op: d, duur: r.real("duration"), tekst: mooi, gehoord: r.tekst("asrText"), bron: "wispr"))
            }
            if leeg > 0 { v.niet.append(leeg == 1 ? "1 dictaat zonder tekst" : "\(leeg) dictaten zonder tekst") }
        }
        if db.heeft("Dictionary") {
            let wat = db.kolommen("Dictionary")
            if wat.contains("phrase") {
                var weg = 0
                for r in try db.rijen("SELECT * FROM Dictionary ORDER BY phrase") {
                    let p = r.tekst("phrase").trimmingCharacters(in: .whitespacesAndNewlines), n = r.tekst("replacement").trimmingCharacters(in: .whitespacesAndNewlines)
                    if r.bool("isDeleted") || p.isEmpty { weg += 1; continue }
                    let blok = r.bool("isSnippet") || n.count > 80
                    if blok, n.isEmpty || n.count > 4000 { v.niet.append("1 tekstblok \(n.isEmpty ? "zonder tekst" : "dat te lang is")"); continue }
                    v.woorden.append(.init(woord: n.isEmpty ? p : n, anders: n.isEmpty || n == p ? [] : [p], blok: blok, bron: "wispr"))
                }
                if weg > 0 { v.niet.append(weg == 1 ? "1 woord dat je in Wispr Flow had verwijderd" : "\(weg) woorden die je in Wispr Flow had verwijderd") }
            } else { v.niet.append("De woordenlijst: Wispr Flow bewaart die anders dan deze versie kent") }
        } else { v.niet.append("Er is geen woordenlijst gevonden") }
        return v
    }
    /// Hetzelfde dictaat houdt hetzelfde kenmerk, zodat twee keer overnemen niets dubbel zet.
    static func kenmerk(_ d: Date, _ t: String) -> String { "wispr-\(Int(d.timeIntervalSince1970.rounded()))-" + SHA256.hash(data: Data(t.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() }
    public static let zonderTranscript = "Wispr Flow bewaart het transcript niet leesbaar op deze Mac. Plak het overleg als Markdown om het aan te vullen."

    /// "Copy as Markdown" uit Wispr Flow: titel, aanwezigen, notities, samenvatting en transcript.
    public static func markdown(_ t: String, nu: Date = .now) throws -> Pakket {
        let regels = t.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let kop = #/\[(\d{1,3}(?::\d{2}){1,2})\]\s*([^:]{1,80}):\s*(.*)/#
        var titel = "", deel = "", delen: [String: [String]] = [:], alineas: [Pakket.Alinea] = []
        for r in regels {
            if titel.isEmpty, r.hasPrefix("# ") { titel = r.dropFirst(2).trimmingCharacters(in: .whitespaces); continue }
            if r.hasPrefix("## "), case let n = r.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased(), ["meeting info", "user notes", "summary", "transcript"].contains(n) { deel = n; continue }
            guard deel == "transcript" else { delen[deel, default: []].append(r); continue }
            if let m = r.trimmingCharacters(in: .whitespaces).wholeMatch(of: kop) {
                alineas.append(.init(start: m.1.split(separator: ":").reduce(0.0) { $0 * 60 + Double($1)! }, spreker: String(m.2).trimmingCharacters(in: .whitespaces), tekst: String(m.3).replacingOccurrences(of: "[live]", with: "").trimmingCharacters(in: .whitespaces)))
            } else if !alineas.isEmpty, !r.trimmingCharacters(in: .whitespaces).isEmpty { alineas[alineas.count - 1].tekst += "\n" + r }
        }
        func van(_ n: String) -> String { (delen[n] ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        alineas.removeAll { $0.tekst.isEmpty }
        guard !titel.isEmpty, !(alineas.isEmpty && van("summary").isEmpty && van("user notes").isEmpty) else { throw Fout("Dit lijkt geen overleg uit Wispr Flow. Kies daar bij het overleg de drie puntjes en dan Copy as Markdown.") }
        // Zonder kenmerk van Wispr: dezelfde tekst twee keer plakken geeft hetzelfde gesprek.
        let id = "wispr-md-" + SHA256.hash(data: Data((titel + (alineas.first?.tekst ?? van("summary"))).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        var p = Pakket(bronId: id, titel: titel == "Untitled" ? "Zonder titel" : titel, start: nu, duur: alineas.last.map { $0.start + 10 } ?? 0); p.bron = "wispr"
        p.alineas = alineas; p.eigenNotities = van("user notes"); p.notities = van("summary"); p.ruw = t
        p.aanwezigen = namen(van("meeting info").replacing(#/(?i)\**\s*(attendees|participants)\s*:?\s*\**:?/#, with: "").replacingOccurrences(of: "- ", with: ""))
        return p
    }

    // MARK: Hulp

    static func namen(_ t: String) -> [String] {
        if let a = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [Any] { return a.compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["name"] as? String) }.filter { !$0.isEmpty } }
        return t.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" }).map { $0.replacing(#/[<(][^>)]*[>)]/#, with: "").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// Notities kunnen gewone tekst, HTML of een bewerkersboom zijn.
    static func plat(_ t: String) -> String {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("{") || s.hasPrefix("["), let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)) { return boom(j).replacing(#/\n{3,}/#, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard s.contains(#/<(p|div|ul|ol|li|h[1-6]|br)\b/#) else { return s }
        let r = s.replacing(#/(?i)<li[^>]*>/#, with: "- ").replacing(#/(?i)<br\s*/?>|</(p|div|li|ul|ol|h[1-6])>/#, with: "\n").replacing(#/<[^>]+>/#, with: "").replacingOccurrences(of: "&nbsp;", with: " ")
        return Granola.ontsnap(r).replacing(#/\n{3,}/#, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func boom(_ j: Any) -> String {
        if let a = j as? [Any] { return a.map(boom).joined() }
        guard let d = j as? [String: Any] else { return "" }
        if let t = d["text"] as? String { return t }
        let soort = (d["type"] as? String ?? "").lowercased(), binnen = ["content", "children", "root", "document", "blocks"].compactMap { d[$0] }.map(boom).joined()
        if binnen.isEmpty, let m = (d["markdown"] ?? d["summary"]) as? String { return m }
        if soort.contains("item") { return "- " + binnen.trimmingCharacters(in: .newlines) + "\n" }
        return ["paragraph", "heading", "p", "h1", "h2", "h3"].contains(soort) ? binnen + "\n" : binnen
    }
    /// Datums staan er als tekst, of als seconden of milliseconden.
    static func datum(_ w: SQLWaarde?) -> Date? {
        switch w {
        case .int(let n) where n > 0: Date(timeIntervalSince1970: n > 100_000_000_000 ? Double(n) / 1000 : Double(n))
        case .real(let n) where n > 0: Date(timeIntervalSince1970: n > 100_000_000_000 ? n / 1000 : n)
        case .tekst(let t): Granola.datum(t)
        default: nil
        }
    }

    /// Een database van een ander programma, alleen om te lezen.
    final class Vreemd {
        private var db: OpaquePointer?
        init(_ u: URL) throws {
            // Ligt er nog ongesloten werk naast, dan moet dat mee. Anders lezen zonder ook maar iets aan te raken.
            let wal = ((try? FileManager.default.attributesOfItem(atPath: u.path + "-wal"))?[.size] as? Int ?? 0) > 0
            let adres = u.absoluteString
            for vast in wal ? [false, true] : [true] {
                if sqlite3_open_v2(adres + (vast ? "?immutable=1" : "?mode=ro"), &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, (try? rijen("SELECT count(*) FROM sqlite_master")) != nil { return }
                sqlite3_close(db); db = nil
            }
            throw Fout("De gegevens van Wispr Flow zijn niet te openen. Sluit Wispr Flow en probeer het opnieuw.")
        }
        deinit { sqlite3_close(db) }
        func heeft(_ t: String) -> Bool { !kolommen(t).isEmpty }
        func kolommen(_ t: String) -> Set<String> { Set(((try? rijen("SELECT name FROM pragma_table_info('\(t)')")) ?? []).map { $0.tekst("name") }) }
        func rijen(_ sql: String) throws -> [Rij] {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Fout("Wispr Flow bewaart zijn gegevens anders dan deze versie kent.") }
            defer { sqlite3_finalize(st) }
            var uit: [Rij] = []
            while true {
                let rc = sqlite3_step(st); if rc == SQLITE_DONE { return uit }
                guard rc == SQLITE_ROW else { throw Fout("De gegevens van Wispr Flow zijn niet volledig te lezen.") }
                var r: Rij = [:]
                for k in 0..<sqlite3_column_count(st) {
                    let n = String(cString: sqlite3_column_name(st, k))
                    switch sqlite3_column_type(st, k) {
                    case SQLITE_INTEGER: r[n] = .int(sqlite3_column_int64(st, k))
                    case SQLITE_FLOAT: r[n] = .real(sqlite3_column_double(st, k))
                    case SQLITE_TEXT: r[n] = .tekst(String(cString: sqlite3_column_text(st, k)))
                    default: r[n] = .null
                    }
                }
                uit.append(r)
            }
        }
    }
}
