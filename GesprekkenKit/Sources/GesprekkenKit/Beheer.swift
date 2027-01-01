import Foundation

/// Verwijderen, verplaatsen, nakijken en ordenen.
extension Archief {
    private func ieder(_ ids: [String], _ sql: String, _ voor: [SQLWaarde] = []) throws { for i in ids { try db.uitvoeren(sql, voor + [.tekst(i)]) } }

    // MARK: Prullenbak

    public func naarPrullenbak(_ ids: [String]) throws { try db.transactie { try ieder(ids, "UPDATE gesprek SET verwijderd = ?, nagekeken = 1 WHERE id = ? AND verwijderd IS NULL", [.real(Date().timeIntervalSince1970)]) }; try schrijfBinnen() }
    public func zetTerug(_ ids: [String]) throws { try db.transactie { try ieder(ids, "UPDATE gesprek SET verwijderd = NULL WHERE id = ?") }; try schrijfBinnen() }

    /// Alleen wat al in de prullenbak ligt. Het kenmerk blijft bekend, zodat de ophaalronde het niet opnieuw binnenhaalt.
    public func wisDefinitief(_ ids: [String]) throws {
        var audio: [String] = []
        try db.transactie {
            for i in ids {
                guard let g = try db.rijen("SELECT bron, bron_id, audio_bestand FROM gesprek WHERE id = ? AND verwijderd IS NOT NULL", [.tekst(i)]).first else { continue }
                try db.uitvoeren("INSERT OR IGNORE INTO weg (bron, bron_id) VALUES (?, ?)", [.tekst(g.tekst("bron")), .tekst(g.tekst("bron_id"))])
                try db.uitvoeren("DELETE FROM zoek WHERE gesprek = ?", [.tekst(i)])
                try db.uitvoeren("DELETE FROM gesprek WHERE id = ?", [.tekst(i)])
                // In het logboek van Claude blijft geen tekst uit dit gesprek achter.
                try db.uitvoeren("UPDATE claude_wijziging SET oud = '', nieuw = '', toon_oud = '', toon_nieuw = '', wat = NULL, stand = CASE stand WHEN 0 THEN 2 ELSE stand END WHERE gesprek = ? AND soort <> 'plaats'", [.tekst(i)])
                if let a = g.tekstOfNil("audio_bestand") { audio.append(a) }
            }
        }
        for a in audio { try? FileManager.default.removeItem(at: plek.audio.appendingPathComponent(a)) }
        try schrijfBinnen()
    }
    public func inPrullenbak() throws -> Int { try db.rijen("SELECT count(*) AS n FROM gesprek WHERE verwijderd IS NOT NULL").first?.int("n") ?? 0 }

    // MARK: Mappen

    /// Zonder map: haalt ze overal uit. Wat je zelf plaatst, verplaatst de app nooit meer.
    public func verplaats(_ ids: [String], naar map: Int?) throws {
        try db.transactie {
            try ieder(ids, "DELETE FROM gesprek_map WHERE gesprek = ?")
            if let m = map { try ieder(ids, "INSERT INTO gesprek_map (map, gesprek) SELECT ?, id FROM gesprek WHERE id = ?", [.int(Int64(m))]) }
            try ieder(ids, "UPDATE gesprek SET geordend = 1 WHERE id = ?")
        }
    }
    /// Waar gesprekken nu staan, om een verplaatsing te kunnen terugdraaien.
    public struct Plaats: Sendable { let gesprek: String, map: Int?, auto: Bool, geordend: Bool }
    public func plaatsen(_ ids: [String]) throws -> [Plaats] {
        try ids.flatMap { try db.rijen("SELECT g.id, geordend, gm.map, gm.auto FROM gesprek g LEFT JOIN gesprek_map gm ON gm.gesprek = g.id WHERE g.id = ?", [.tekst($0)]) }
            .map { .init(gesprek: $0.tekst("id"), map: $0.intOfNil("map"), auto: $0.bool("auto"), geordend: $0.bool("geordend")) }
    }
    public func herstel(_ p: [Plaats]) throws {
        try db.transactie {
            try ieder(Array(Set(p.map(\.gesprek))), "DELETE FROM gesprek_map WHERE gesprek = ?")
            for x in p {
                if let m = x.map { try db.uitvoeren("INSERT OR IGNORE INTO gesprek_map (gesprek, map, auto) VALUES (?, ?, ?)", [.tekst(x.gesprek), .int(Int64(m)), .int(x.auto ? 1 : 0)]) }
                try db.uitvoeren("UPDATE gesprek SET geordend = ? WHERE id = ?", [.int(x.geordend ? 1 : 0), .tekst(x.gesprek)])
            }
        }
    }
    @discardableResult public func nieuweMap(_ naam: String) throws -> Int {
        let n = naam.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty else { throw Fout("Geef de map een naam.") }
        // Bestaat de naam al, dan is dat de map.
        if let m = try mappen().first(where: { $0.naam.lowercased() == n.lowercased() }) { return m.id }
        return try db.transactie { try db.uitvoeren("INSERT INTO map (naam) VALUES (?)", [.tekst(n)]); let id = db.laatsteId(); try erfAfscherming(id, n); return id }
    }
    public func hernoemMap(_ id: Int, _ naam: String) throws {
        let n = naam.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty else { return }
        try db.transactie { try db.uitvoeren("UPDATE map SET naam = ? WHERE id = ?", [.tekst(n), .int(Int64(id))]); try erfAfscherming(id, n) }
    }
    /// De gesprekken blijven en staan daarna zonder map.
    public func verwijderMap(_ id: Int) throws {
        try db.transactie {
            try db.uitvoeren("UPDATE gesprek SET geordend = 1 WHERE id IN (SELECT gesprek FROM gesprek_map WHERE map = ?)", [.int(Int64(id))])
            try db.uitvoeren("DELETE FROM gesprek_map WHERE map = ?", [.int(Int64(id))])
            try db.uitvoeren("UPDATE map SET verwijderd = 1 WHERE id = ?", [.int(Int64(id))])
        }
    }

    // MARK: Nieuw binnen

    public func nagekeken(_ ids: [String]) throws { try db.transactie { try ieder(ids, "UPDATE gesprek SET nagekeken = 1 WHERE id = ?") } }

    /// Zet gesprekken zonder map in de map waar ze volgens hun titel horen. Alleen bij een duidelijke uitkomst; het is overal terug te zien.
    @discardableResult public func orden() throws -> Int {
        let mappen = try mappen()
        guard !mappen.isEmpty else { return 0 }
        // Alleen leren van wat Krisp of jij zelf plaatste, niet van eigen eerdere keuzes.
        let geplaatst = try db.rijen("SELECT g.titel, gm.map FROM gesprek g JOIN gesprek_map gm ON gm.gesprek = g.id WHERE gm.auto = 0 AND g.verwijderd IS NULL").map { (Titel($0.tekst("titel")), $0.int("map")) }
        let los = try db.rijen("SELECT id, titel FROM gesprek g WHERE geordend = 0 AND verwijderd IS NULL AND NOT EXISTS (SELECT 1 FROM gesprek_map m WHERE m.gesprek = g.id)")
        var n = 0
        try db.transactie {
            for g in los {
                guard let m = Titel(g.tekst("titel")).map(mappen, geplaatst) else { continue }
                try db.uitvoeren("INSERT INTO gesprek_map (gesprek, map, auto) VALUES (?, ?, 1)", [.tekst(g.tekst("id")), .int(Int64(m))])
                try db.uitvoeren("UPDATE gesprek SET geordend = 1, nagekeken = 0 WHERE id = ?", [.tekst(g.tekst("id"))]); n += 1
            }
        }
        return n
    }
}

/// Een titel in losse woorden, om te zien welke gesprekken bij elkaar horen.
struct Titel {
    let woorden: Set<String>, begin: String?
    private static let leeg: Set<String> = ["overleg", "project", "projecten", "intern", "algemeen", "vergadering", "bespreking", "meeting", "sync", "call", "teams", "zoom", "gesprek", "opname", "en", "de", "het", "een", "van", "met", "over", "voor", "in", "op", "bij",
        "januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september", "oktober", "november", "december", "maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag", "zondag", "week", "zonder", "titel"]
    init(_ t: String) {
        woorden = Self.uiteen(t)
        // "Hoogeveen, overleg medici": wat voor het streepje staat is vaak het project.
        let d = t.replacingOccurrences(of: "\u{2014}", with: "|").replacingOccurrences(of: "\u{2013}", with: "|").replacingOccurrences(of: " - ", with: "|").replacingOccurrences(of: ":", with: "|").split(separator: "|", maxSplits: 1)
        let b = d.count == 2 ? Self.uiteen(String(d[0])).sorted().joined(separator: " ") : ""
        begin = b.isEmpty ? nil : b
    }
    static func uiteen(_ t: String) -> Set<String> {
        Set(t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split { !($0.isLetter || $0.isNumber) }.map(String.init).filter { $0.count > 1 && !$0.allSatisfy(\.isNumber) && !leeg.contains($0) })
    }
    func map(_ mappen: [Map], _ geplaatst: [(Titel, Int)]) -> Int? {
        guard !woorden.isEmpty else { return nil }
        func eens(_ m: [Int], minstens: Int) -> Int? { let t = Dictionary(grouping: m) { $0 }.mapValues(\.count); guard m.count >= minstens, let b = t.max(by: { $0.value < $1.value }), Double(b.value) >= 0.8 * Double(m.count) else { return nil }; return b.key }
        // 1. Dezelfde titel, zoals een terugkerend overleg.
        if let m = eens(geplaatst.filter { $0.0.woorden == woorden }.map(\.1), minstens: 1) { return m }
        // 2. De naam van de map staat in de titel. De langste naam wint; bij gelijkspel niets doen.
        let past = mappen.map { ($0.id, Self.uiteen($0.naam)) }.filter { !$0.1.isEmpty && $0.1.isSubset(of: woorden) }.sorted { $0.1.count > $1.1.count }
        if let p = past.first, past.count == 1 || past[1].1.count < p.1.count { return p.0 }
        // 3. Hetzelfde begin als andere gesprekken die allemaal in één map staan.
        if past.isEmpty, let b = begin { return eens(geplaatst.filter { $0.0.begin == b }.map(\.1), minstens: 2) }
        return nil
    }
}

/// Wanneer de wekelijkse ronde aan de beurt is, en hoe de laatste ging. Zonder titels of andere inhoud.
public struct Ronde: Codable, Sendable, Equatable {
    public var gelukt: Date?
    public var laatst: Date?
    public var nieuw = 0
    public var mislukt = 0
    public var fout: String?
    public init() {}

    public static func lees(_ p: Plek, _ bron: String = "krisp") -> Ronde { (try? JSONDecoder().decode(Ronde.self, from: Data(contentsOf: bestand(p, bron)))) ?? Ronde() }
    public func schrijf(_ p: Plek, _ bron: String = "krisp") { try? JSONEncoder().encode(self).write(to: Self.bestand(p, bron), options: .atomic) }
    private static func bestand(_ p: Plek, _ bron: String) -> URL { bron == "krisp" ? p.ronde : p.map.appendingPathComponent("ronde-\(bron).json") }

    private static let moment = DateComponents(hour: 17, minute: 0, weekday: 6)
    /// Elke vrijdag om 17:00. Stond de Mac toen uit, dan is de ronde nog steeds aan de beurt.
    public func aanDeBeurt(_ nu: Date = .now, _ k: Calendar = .current) -> Bool {
        guard let vorige = k.nextDate(after: nu.addingTimeInterval(1), matching: Self.moment, matchingPolicy: .nextTime, direction: .backward) else { return false }
        return (gelukt ?? .distantPast) < vorige
    }
    public static func volgende(_ nu: Date = .now, _ k: Calendar = .current) -> Date? { k.nextDate(after: nu, matching: moment, matchingPolicy: .nextTime) }
}
