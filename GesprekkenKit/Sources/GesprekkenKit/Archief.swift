import Foundation
import CryptoKit

public struct Gesprek: Identifiable, Hashable, Sendable {
    public let id: String
    public var titel: String
    public let start: Date
    public let duur: Double
    /// Alleen wie een echte naam heeft.
    public let sprekers: [String]
    public let zonderNaam: Int
    public let heeftTranscript: Bool
    public let heeftAudio: Bool
    public let meldingen: [String]
    /// De eerste map, en of de app die zelf koos.
    public let map: String?
    public let zelfGeordend: Bool
    public let nieuw: Bool
    /// Zelf opgenomen, dus niet uit Krisp.
    public let eigen: Bool
    /// Er staan nog controlevragen open.
    public let controle: Bool
    public let verwijderd: Date?
    /// Wat er bij het nakijken opviel.
    public let aandacht: [String]
}
public struct Spreker: Identifiable, Hashable, Sendable { public let id: Int; public let label: String; public var naam: String; public let volgorde: Int }
public struct Alinea: Identifiable, Hashable, Sendable { public let id: Int; public let start: Double; public let spreker: Int?; public var tekst: String; public let bewerkt: Bool }
public struct Actie: Identifiable, Hashable, Sendable { public let id: Int; public let gesprek: String; public let gesprekTitel: String; public let start: Date; public let titel: String; public let eigenaar: String?
    /// De titel zonder de naam van de eigenaar ervoor: "om een zaal te regelen".
    public let rest: String?
    public var klaar: Bool
    /// Toegevoegd door Claude.
    public let vanClaude: Bool }
public struct Map: Identifiable, Hashable, Sendable {
    public let id: Int; public let naam: String; public let aantal: Int
    /// "Provincie · TS-NRD" hoort bij de groep Provincie.
    public static let scheiding = " · "
    public static func groep(_ n: String) -> String? { n.range(of: scheiding).map { String(n[..<$0.lowerBound]) } }
    public static func kort(_ n: String) -> String { n.range(of: scheiding).map { String(n[$0.upperBound...]) } ?? n }
    public var groep: String? { Self.groep(naam) }
    public var kort: String { Self.kort(naam) }
}
public struct Tag: Identifiable, Hashable, Sendable { public var id: String { naam }; public let naam: String; public let aantal: Int }
public struct Treffer: Identifiable, Hashable, Sendable {
    public enum Soort: String, Sendable { case titel, notitie, transcript, actie }
    public let id: Int64; public let gesprek: String; public let soort: Soort; public let alinea: Int?
    /// Met \u{2} en \u{3} rond de gevonden woorden.
    public let fragment: String
}
public struct Inhoud: Sendable {
    public let personen: [Persoon]; public let alineas: [Alinea]; public let acties: [Actie]
    public let notities: String; public let eigenNotities: String; public let kernpunten: [String]
    public let samenvatting: Samenvatting?
    /// Door Claude geschreven, los van je eigen notities.
    public let notule: String
    public let mappen: [String]; public let tags: [String]; public let aanwezigen: [String]; public let url: String?
}
public enum Filter: Hashable, Sendable { case alles, nieuw, controle, prullenbak, zonderMap, map(Int), groep(String), tag(String) }

/// De ontgrendelde kluis.
public final class Archief: @unchecked Sendable {
    public let plek: Plek
    let db: Database
    /// Staat een woord in een gewoon woordenboek? De app vult dit in; zonder woordenboek blijft elk kleingeschreven woord met rust.
    public var gewoon: @Sendable (String) -> Bool = { _ in true }
    private let prive: Curve25519.KeyAgreement.PrivateKey

    public init(_ plek: Plek, master: Data) throws {
        self.plek = plek
        try plek.maakMappen()
        db = try Database(pad: plek.database, sleutel: Kluis.databasesleutel(master))
        try Schema.bijwerken(db)
        guard let p = try db.rijen("SELECT waarde FROM instelling WHERE sleutel = 'postvak_prive'").first?.blob("waarde") else {
            throw Fout("De sleutel van het postvak ontbreekt.")
        }
        prive = try .init(rawRepresentation: p)
        // Iemand anders zijn sleutel in kluis.json zou nieuwe gesprekken laten weglekken.
        guard try KluisMeta.lees(plek.meta).postvak == prive.publicKey.rawRepresentation.base64EncodedString() else {
            throw Fout("De postvaksleutel in kluis.json klopt niet met de kluis. Er is mogelijk aan het bestand gezeten.")
        }
        // Vanaf versie 2 staan in de zoekindex de namen in plaats van de codes van Krisp.
        if try db.rijen("SELECT 1 FROM instelling WHERE sleutel = 'index2'").isEmpty {
            try db.transactie {
                for g in try db.rijen("SELECT id FROM gesprek") { try herindexeer(g.tekst("id")) }
                try db.uitvoeren("INSERT INTO instelling (sleutel, waarde) VALUES ('index2', 1)")
            }
        }
        try schrijfBinnen()
    }

    // MARK: Inlezen

    /// Alles wat in het postvak ligt in de database zetten. Geeft het aantal en eventuele fouten terug.
    func opent(_ u: URL) throws -> Pakket { try Postvak.open(u, prive: prive) }
    func opentDictaat(_ u: URL) throws -> Dictaat { try Dictaatbus.open(u, prive: prive) }
    public func aanmelding(_ bron: String) throws -> Data { try Aanmeldbewijs.open(bron, plek, prive: prive) }
    /// Een overleg uit Wispr dat er al staat zonder transcript: daar hoort een geplakte tekst met dezelfde titel bij.
    public func zelfdeUitWispr(_ titel: String) throws -> String? {
        let r = try db.rijen("SELECT bron_id FROM gesprek g WHERE bron = 'wispr' AND bron_id NOT LIKE 'wispr-%' AND titel = ? AND verwijderd IS NULL AND NOT EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id)", [.tekst(titel)])
        return r.count == 1 ? r[0].tekst("bron_id") : nil
    }
    public func verwerkPostvak(stop: () -> Bool = { false }, stap: (_ nog: Int) -> Void = { _ in }) -> (nieuw: Int, fouten: [String]) {
        var n = 0, fouten: [String] = []
        let wacht = Postvak.wachtend(plek)
        for (k, u) in wacht.enumerated() {
            if stop() { break }
            defer { stap(wacht.count - k - 1) }
            do { try neem(Postvak.open(u, prive: prive)); try FileManager.default.removeItem(at: u); n += 1 }
            catch { fouten.append("\(u.lastPathComponent): \(error.localizedDescription)") }
        }
        if n > 0 { try? schrijfBinnen() }
        return (n, fouten)
    }

    private func neem(_ p: Pakket) throws {
        if try !db.rijen("SELECT 1 FROM weg WHERE bron = ? AND bron_id = ?", [.tekst(p.bron), .tekst(p.bronId)]).isEmpty {
            if let b = p.audio?.bestand, b == URL(fileURLWithPath: b).lastPathComponent, b.hasSuffix(".gspa") { try? FileManager.default.removeItem(at: plek.postvak.appendingPathComponent(b)) }
            return
        }
        let oud = try db.rijen("SELECT id, audio_bestand, notities, eigen_notities, (SELECT count(*) FROM alinea a WHERE a.gesprek = g.id) AS n FROM gesprek g WHERE bron = ? AND bron_id = ?", [.tekst(p.bron), .tekst(p.bronId)]).first
        // Nooit iets overschrijven wat er al is: een tweede import vult alleen aan.
        var audio = p.audio
        if let a = audio {
            guard a.bestand == URL(fileURLWithPath: a.bestand).lastPathComponent, a.bestand.hasSuffix(".gspa") else { throw Fout("Onbruikbare bestandsnaam.") }
            let fm = FileManager.default, van = plek.postvak.appendingPathComponent(a.bestand)
            if oud?.tekstOfNil("audio_bestand") != nil {
                try? fm.removeItem(at: van); audio = nil
            } else {
                // Naam uit de sleutel: na een onderbreking wordt hetzelfde bestand teruggevonden.
                let naam = SHA256.hash(data: a.sleutel).prefix(16).map { String(format: "%02x", $0) }.joined() + ".gspa"
                let naar = plek.audio.appendingPathComponent(naam)
                if !fm.fileExists(atPath: naar.path) {
                    guard fm.fileExists(atPath: van.path) else { throw Fout("De audio hoort erbij, maar ontbreekt.") }
                    try fm.moveItem(at: van, to: naar)
                }
                let l = try AudioLezer(naar, sleutel: a.sleutel); try l.controleer()
                guard l.lengte == a.lengte else { throw Fout("De audio is niet volledig.") }
                audio?.bestand = naam
            }
        }
        // Buiten de transactie: het woordenboek van macOS hoort bij de hoofdthread, en die mag nooit op de database wachten.
        let woordlijst = Woordenlijst(try woorden()), teksten = oud?.int("n") ?? 0 == 0 ? p.alineas.map { woordlijst.verbeter($0.tekst, gewoon: gewoon) } : []
        try db.transactie {
            let id = oud?.tekst("id") ?? UUID().uuidString
            if oud == nil {
                try db.uitvoeren("INSERT INTO gesprek (id, bron, bron_id, titel, start, einde, duur, url, eigenaar, aanwezigen, kernpunten, ruw, toegevoegd, nagekeken, controle) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,0,\(p.bron == "opname" ? 1 : 0))",
                    [.tekst(id), .tekst(p.bron), .tekst(p.bronId), .tekst(p.titel), .real(p.start.timeIntervalSince1970), p.einde.map { .real($0.timeIntervalSince1970) } ?? .null,
                     .real(p.duur), p.url.map { .tekst($0) } ?? .null, p.eigenaar.map { .tekst($0) } ?? .null, .tekst(json(p.aanwezigen)), .tekst(json(p.kernpunten)), .tekst(p.ruw), .real(Date().timeIntervalSince1970)])
                try index(p.titel, id, "titel")
            }
            try db.uitvoeren("UPDATE gesprek SET meldingen = ? WHERE id = ?", [.tekst(json(p.meldingen)), .tekst(id)])
            if let a = audio {
                try db.uitvoeren("UPDATE gesprek SET audio_bestand = ?, audio_sleutel = ?, audio_uti = ?, audio_lengte = ? WHERE id = ?",
                    [.tekst(a.bestand), .blob(a.sleutel), a.uti.map { .tekst($0) } ?? .null, .int(Int64(a.lengte)), .tekst(id)])
            }
            if !p.notities.isEmpty, oud?.tekst("notities") ?? "" == "" {
                try db.uitvoeren("UPDATE gesprek SET notities = ? WHERE id = ?", [.tekst(p.notities), .tekst(id)])
            }
            if !p.eigenNotities.isEmpty, oud?.tekst("eigen_notities") ?? "" == "" {
                try db.uitvoeren("UPDATE gesprek SET eigen_notities = ? WHERE id = ?", [.tekst(p.eigenNotities), .tekst(id)])
            }
            if oud?.int("n") ?? 0 == 0 { try zetTranscript(p.alineas, teksten, id) }
            // Granola noemt geen duur; die blijkt pas uit het transcript.
            if oud != nil, p.duur > 0 { try db.uitvoeren("UPDATE gesprek SET duur = ? WHERE id = ? AND duur <= 0", [.real(p.duur), .tekst(id)]) }
            if try db.rijen("SELECT 1 FROM actie WHERE gesprek = ? AND claude = 0 LIMIT 1", [.tekst(id)]).isEmpty {
                for (i, a) in p.acties.enumerated() {
                    try db.uitvoeren("INSERT INTO actie (gesprek, bron_id, volgorde, titel, eigenaar, klaar) VALUES (?,?,?,?,?,?)",
                        [.tekst(id), a.id.map { .tekst($0) } ?? .null, .int(Int64(i)), .tekst(a.titel), a.eigenaar.map { .tekst($0) } ?? .null, .int(a.klaar ? 1 : 0)])
                }
            }
            for m in p.mappen {
                // Een map uit Granola of Wispr die hier al zo heet, is dezelfde map.
                if p.bron != "krisp", let er = try db.rijen("SELECT id FROM map WHERE naam = ? COLLATE NOCASE AND bron_id IS NOT ? AND verwijderd = 0 LIMIT 1", [.tekst(m.naam), .tekst(m.id)]).first {
                    try db.uitvoeren("INSERT OR IGNORE INTO gesprek_map (gesprek, map) SELECT ?, ? WHERE NOT EXISTS (SELECT 1 FROM gesprek WHERE id = ? AND geordend = 1)", [.tekst(id), .int(Int64(er.int("id"))), .tekst(id)]); continue
                }
                let was = try db.rijen("SELECT 1 FROM map WHERE bron_id = ?", [.tekst(m.id)]).isEmpty
                try db.uitvoeren("INSERT INTO map (bron_id, naam) VALUES (?, ?) ON CONFLICT (bron_id) DO NOTHING", [.tekst(m.id), .tekst(m.naam)])
                if was { try erfAfscherming(Int(laatsteId()), m.naam) }
                try db.uitvoeren("INSERT OR IGNORE INTO gesprek_map (gesprek, map) SELECT ?, id FROM map WHERE bron_id = ? AND verwijderd = 0 AND NOT EXISTS (SELECT 1 FROM gesprek WHERE id = ? AND geordend = 1)", [.tekst(id), .tekst(m.id), .tekst(id)])
            }
            for t in p.tags { try db.uitvoeren("INSERT OR IGNORE INTO gesprek_tag VALUES (?, ?)", [.tekst(id), .tekst(t)]) }
            try herindexeer(id)
        }
    }

    /// Notities en acties opnieuw in de zoekindex, met de namen van nu.
    func herindexeer(_ id: String) throws {
        try db.uitvoeren("DELETE FROM zoek WHERE gesprek = ? AND soort IN ('notitie', 'actie')", [.tekst(id)])
        let n = try namen(id)[id] ?? [:]
        for g in try db.rijen("SELECT notities, eigen_notities, samenvatting, notule FROM gesprek WHERE id = ?", [.tekst(id)]) {
            for t in [g.tekst("notities"), g.tekst("eigen_notities"), g.tekst("notule"), Samenvatting(g.tekst("samenvatting"), n)?.tekst ?? ""] where !t.isEmpty { try index(Namen.vul(t, n), id, "notitie") }
        }
        for a in try db.rijen("SELECT titel FROM actie WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)]) { try index(Namen.vul(a.tekst("titel"), n), id, "actie") }
    }

    /// Per gesprek: van de naam die Krisp gaf naar de naam van nu.
    func namen(_ id: String? = nil) throws -> [String: [String: String]] {
        var uit: [String: [String: String]] = [:]
        for r in try db.rijen("SELECT gesprek, label, naam FROM spreker\(id == nil ? "" : " WHERE gesprek = ?")", id.map { [.tekst($0)] } ?? []) {
            uit[r.tekst("gesprek"), default: [:]][Namen.sleutel(r.tekst("label"))] = r.tekst("naam")
        }
        return uit
    }

    private func zetTranscript(_ alineas: [Pakket.Alinea], _ teksten: [String], _ id: String) throws {
        var wie: [String: Int64] = [:]
        for (i, a) in alineas.enumerated() {
            if !a.spreker.isEmpty, wie[a.spreker] == nil {
                try db.uitvoeren("INSERT INTO spreker (gesprek, label, naam, volgorde) VALUES (?,?,?,?)", [.tekst(id), .tekst(a.spreker), .tekst(a.spreker), .int(Int64(wie.count))])
                wie[a.spreker] = try laatsteId()
            }
            let t = teksten[i]
            try db.uitvoeren("INSERT INTO alinea (gesprek, volgorde, start, spreker, tekst, origineel) VALUES (?,?,?,?,?,?)",
                [.tekst(id), .int(Int64(i)), .real(a.start), wie[a.spreker].map { .int($0) } ?? .null, .tekst(t), t == a.tekst ? .null : .tekst(a.tekst)])
            try index(t, id, "transcript", alinea: laatsteId())
        }
    }

    func laatsteId() throws -> Int64 { Int64(try db.rijen("SELECT last_insert_rowid() AS i").first?.int("i") ?? 0) }
    func index(_ tekst: String, _ id: String, _ soort: String, alinea: Int64? = nil) throws {
        try db.uitvoeren("INSERT INTO zoek (tekst, gesprek, soort, alinea) VALUES (?,?,?,?)", [.tekst(tekst), .tekst(id), .tekst(soort), alinea.map { .int($0) } ?? .null])
    }
    func json(_ a: [String]) -> String { String(data: (try? JSONEncoder().encode(a)) ?? Data("[]".utf8), encoding: .utf8)! }
    func lijst(_ s: String) -> [String] { (try? JSONDecoder().decode([String].self, from: Data(s.utf8))) ?? [] }

    /// Alleen gesprekken die compleet zijn: wat nog audio of transcript mist, mag de importeur opnieuw proberen.
    /// Na drie weken komt er bij Krisp niets meer bij; dan niet blijven proberen.
    func schrijfBinnen() throws {
        let ids = try db.rijen("SELECT bron_id FROM gesprek g WHERE (meldingen = '[]' AND (audio_bestand IS NOT NULL OR (bron NOT IN ('krisp', 'opname') AND EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id)))) OR verwijderd IS NOT NULL OR start < ? UNION SELECT bron_id FROM weg", [.real(Date().timeIntervalSince1970 - 21 * 86400)]).map { $0.tekst("bron_id") }
        try JSONEncoder().encode(ids).write(to: plek.binnen, options: .atomic)
    }

    // MARK: Lezen

    public func gesprekken(_ f: Filter = .alles) throws -> [Gesprek] {
        var waar = "", p: [SQLWaarde] = []
        switch f {
        case .alles: waar = "WHERE g.verwijderd IS NULL"
        case .nieuw: waar = "WHERE g.verwijderd IS NULL AND g.nagekeken = 0"
        case .controle: waar = "WHERE g.verwijderd IS NULL AND g.controle = 1 AND EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id)"
        case .prullenbak: waar = "WHERE g.verwijderd IS NOT NULL"
        case .zonderMap: waar = "WHERE g.verwijderd IS NULL AND NOT EXISTS (SELECT 1 FROM gesprek_map m WHERE m.gesprek = g.id)"
        case .map(let m): waar = "WHERE g.verwijderd IS NULL AND g.id IN (SELECT gesprek FROM gesprek_map WHERE map = ?)"; p = [.int(Int64(m))]
        case .groep(let n): let b = n + Map.scheiding; waar = "WHERE g.verwijderd IS NULL AND g.id IN (SELECT gm.gesprek FROM gesprek_map gm JOIN map m ON m.id = gm.map WHERE substr(m.naam, 1, ?) = ?)"; p = [.int(Int64(b.unicodeScalars.count)), .tekst(b)]
        case .tag(let t): waar = "WHERE g.verwijderd IS NULL AND g.id IN (SELECT gesprek FROM gesprek_tag WHERE tag = ?)"; p = [.tekst(t)]
        }
        return try db.rijen("""
            SELECT g.id, bron, titel, start, duur, audio_bestand, audio_duur, meldingen, verwijderd, nagekeken, controle,
              (SELECT m.naam FROM gesprek_map gm JOIN map m ON m.id = gm.map WHERE gm.gesprek = g.id ORDER BY m.naam LIMIT 1) AS map, EXISTS (SELECT 1 FROM gesprek_map gm WHERE gm.gesprek = g.id AND gm.auto = 1) AS zelf,
              EXISTS (SELECT 1 FROM gesprek h WHERE h.id <> g.id AND h.verwijderd IS NULL AND h.start BETWEEN g.start - 120 AND g.start + 120) AS dubbel, EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id) AS tr,
              (SELECT group_concat(naam, char(31)) FROM (SELECT naam FROM spreker s WHERE s.gesprek = g.id AND EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id AND a.spreker = s.id) ORDER BY volgorde)) AS wie
            FROM gesprek g \(waar) ORDER BY start DESC, g.id DESC
            """, p).map {
            var let_op = lijst($0.tekst("meldingen"))
            if let a = $0.realOfNil("audio_duur"), abs(a - $0.real("duur")) > max(5, $0.real("duur") * 0.02) { let_op.append("De audio duurt \(Tijd.kort(a)) in plaats van \(Tijd.kort($0.real("duur"))).") }
            if $0.bool("dubbel") { let_op.append("Misschien dubbel: op hetzelfde moment begon nog een gesprek.") }
            let wie = $0.tekst("wie").split(separator: "\u{1f}").map(String.init)
            return Gesprek(id: $0.tekst("id"), titel: $0.tekst("titel"), start: Date(timeIntervalSince1970: $0.real("start")), duur: $0.real("duur"),
                    sprekers: wie.filter { Namen.nummer($0) == nil }.ontdubbeld(), zonderNaam: wie.filter { Namen.nummer($0) != nil }.count, heeftTranscript: $0.bool("tr"),
                    heeftAudio: $0.tekstOfNil("audio_bestand") != nil, meldingen: lijst($0.tekst("meldingen")), map: $0.tekstOfNil("map"), zelfGeordend: $0.bool("zelf"),
                    nieuw: !$0.bool("nagekeken"), eigen: $0.tekst("bron") == "opname", controle: $0.bool("controle") && $0.bool("tr"), verwijderd: $0.realOfNil("verwijderd").map { Date(timeIntervalSince1970: $0) }, aandacht: let_op)
        }
    }

    public func mappen() throws -> [Map] {
        try db.rijen("SELECT m.id, naam, count(g.id) AS n FROM map m LEFT JOIN gesprek_map gm ON gm.map = m.id LEFT JOIN gesprek g ON g.id = gm.gesprek AND g.verwijderd IS NULL WHERE m.verwijderd = 0 GROUP BY m.id ORDER BY naam COLLATE NOCASE")
            .map { Map(id: $0.int("id"), naam: $0.tekst("naam"), aantal: $0.int("n")) }
    }
    public func tags() throws -> [Tag] {
        try db.rijen("SELECT tag, count(*) AS n FROM gesprek_tag t JOIN gesprek g ON g.id = t.gesprek AND g.verwijderd IS NULL GROUP BY tag ORDER BY tag COLLATE NOCASE").map { Tag(naam: $0.tekst("tag"), aantal: $0.int("n")) }
    }
    public func aantalZonderMap() throws -> Int {
        try db.rijen("SELECT count(*) AS n FROM gesprek g WHERE g.verwijderd IS NULL AND NOT EXISTS (SELECT 1 FROM gesprek_map m WHERE m.gesprek = g.id)").first?.int("n") ?? 0
    }

    public func acties(gesprek: String? = nil) throws -> [Actie] {
        let alle = try namen(gesprek)
        return try db.rijen("SELECT a.id, a.gesprek, g.titel AS gt, g.start, a.titel, a.eigenaar, a.klaar, a.claude FROM actie a JOIN gesprek g ON g.id = a.gesprek WHERE \(gesprek == nil ? "g.verwijderd IS NULL" : "a.gesprek = ?") ORDER BY g.start DESC, a.volgorde",
                     gesprek.map { [.tekst($0)] } ?? []).map {
            let n = alle[$0.tekst("gesprek")] ?? [:], wie = $0.tekstOfNil("eigenaar").map { Namen.toon(n[Namen.sleutel($0)] ?? $0) }
            var titel = Namen.vul($0.tekst("titel"), n), rest: String?
            // De eigenaar staat er soms als gewone tekst, met de naam die Krisp gaf.
            for k in [wie, $0.tekstOfNil("eigenaar")].compactMap({ $0 }) where !k.isEmpty && rest == nil && titel.hasPrefix(k + " ") { rest = String(titel.dropFirst(k.count + 1)) }
            if let r = rest, r.hasPrefix("to ") { titel = r.dropFirst(3).prefix(1).uppercased() + r.dropFirst(4); rest = nil }
            return Actie(id: $0.int("id"), gesprek: $0.tekst("gesprek"), gesprekTitel: $0.tekst("gt"), start: Date(timeIntervalSince1970: $0.real("start")),
                  titel: titel, eigenaar: wie, rest: rest, klaar: $0.bool("klaar"), vanClaude: $0.bool("claude"))
        }
    }

    public func inhoud(_ id: String) throws -> Inhoud {
        guard let g = try db.rijen("SELECT notities, eigen_notities, kernpunten, samenvatting, notule, aanwezigen, url, duur FROM gesprek WHERE id = ?", [.tekst(id)]).first else { throw Fout("Dit gesprek bestaat niet meer.") }
        let n = try namen(id)[id] ?? [:]
        let sprekers = try db.rijen("SELECT id, label, naam, volgorde FROM spreker WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)])
                .map { Spreker(id: $0.int("id"), label: $0.tekst("label"), naam: $0.tekst("naam"), volgorde: $0.int("volgorde")) }
        let alineas = try db.rijen("SELECT id, start, spreker, tekst, origineel FROM alinea WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)])
                .map { Alinea(id: $0.int("id"), start: $0.real("start"), spreker: $0.intOfNil("spreker"), tekst: $0.tekst("tekst"), bewerkt: $0.tekstOfNil("origineel") != nil) }
        return Inhoud(
            personen: Namen.personen(sprekers, alineas, duur: g.real("duur")), alineas: alineas,
            acties: try acties(gesprek: id), notities: Namen.vul(g.tekst("notities"), n), eigenNotities: Namen.vul(g.tekst("eigen_notities"), n), kernpunten: lijst(g.tekst("kernpunten")).map { Namen.vul($0, n) },
            samenvatting: Samenvatting(g.tekst("samenvatting"), n), notule: Namen.vul(g.tekst("notule"), n),
            mappen: try db.rijen("SELECT naam FROM map m JOIN gesprek_map gm ON gm.map = m.id WHERE gm.gesprek = ? ORDER BY naam", [.tekst(id)]).map { $0.tekst("naam") },
            tags: try db.rijen("SELECT tag FROM gesprek_tag WHERE gesprek = ? ORDER BY tag", [.tekst(id)]).map { $0.tekst("tag") },
            aanwezigen: lijst(g.tekst("aanwezigen")), url: g.tekstOfNil("url"))
    }

    public func audio(_ id: String) throws -> (lezer: AudioLezer, uti: String?)? {
        guard let g = try db.rijen("SELECT audio_bestand, audio_sleutel, audio_uti FROM gesprek WHERE id = ?", [.tekst(id)]).first,
              let b = g.tekstOfNil("audio_bestand"), let k = g.blob("audio_sleutel") else { return nil }
        return (try AudioLezer(plek.audio.appendingPathComponent(b), sleutel: k), g.tekstOfNil("audio_uti"))
    }

    /// Zoekt op het begin van elk woord; alle woorden moeten voorkomen. Hoofdletters en accenten maken niet uit.
    public func zoek(_ tekst: String) throws -> [Treffer] {
        let woorden = tekst.split { !($0.isLetter || $0.isNumber) }.map { "\"\($0)\"*" }
        guard !woorden.isEmpty else { return [] }
        return try db.rijen("""
            SELECT z.rowid AS r, z.gesprek, z.soort, z.alinea, snippet(zoek, 0, char(2), char(3), '…', 18) AS f
            FROM zoek z JOIN gesprek g ON g.id = z.gesprek WHERE zoek MATCH ? AND g.verwijderd IS NULL ORDER BY g.start DESC, z.rowid LIMIT 400
            """, [.tekst(woorden.joined(separator: " "))]).compactMap {
            guard let s = Treffer.Soort(rawValue: $0.tekst("soort")) else { return nil }
            return Treffer(id: Int64($0.int("r")), gesprek: $0.tekst("gesprek"), soort: s, alinea: $0.intOfNil("alinea"), fragment: $0.tekst("f"))
        }
    }

    public func controle() throws -> [Controleregel] {
        try db.rijen("SELECT id, titel, start, duur, notities, audio_bestand, audio_duur, meldingen, bron, url, (SELECT count(*) FROM alinea a WHERE a.gesprek = g.id) AS n, (SELECT count(*) FROM actie a WHERE a.gesprek = g.id) AS ac FROM gesprek g WHERE g.verwijderd IS NULL ORDER BY start DESC").map {
            Controleregel(id: $0.tekst("id"), titel: $0.tekst("titel"), start: Date(timeIntervalSince1970: $0.real("start")), duur: $0.real("duur"), alineas: $0.int("n"),
                          notities: !$0.tekst("notities").isEmpty, acties: $0.int("ac"), audioDuur: $0.realOfNil("audio_duur"), heeftAudio: $0.tekstOfNil("audio_bestand") != nil, meldingen: lijst($0.tekst("meldingen")),
                          bron: $0.tekst("bron"), url: $0.tekstOfNil("url").flatMap(URL.init(string:)))
        }
    }

    // MARK: Wijzigen

    public func hernoem(_ id: String, _ titel: String) throws {
        let t = titel.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
        try db.transactie { try schrijfTitel(id, t) }
    }
    /// Geeft sprekers een naam. Zonder naam komt die van Krisp terug.
    public func noem(_ sprekers: [Int], _ naam: String?) throws {
        var n = naam?.trimmingCharacters(in: .whitespacesAndNewlines); guard n != "" else { return }
        // Doet iemand met deze naam al mee, dan telt die schrijfwijze.
        if let k = n?.lowercased(), let s = sprekers.first,
           let er = try db.rijen("SELECT id, naam FROM spreker WHERE gesprek = (SELECT gesprek FROM spreker WHERE id = ?)", [.int(Int64(s))]).first(where: { !sprekers.contains($0.int("id")) && $0.tekst("naam").lowercased() == k }) { n = er.tekst("naam") }
        try db.transactie {
            for s in sprekers { try db.uitvoeren("UPDATE spreker SET naam = coalesce(?, label) WHERE id = ?", [n.map { .tekst($0) } ?? .null, .int(Int64(s))]) }
            if let s = sprekers.first, let g = try db.rijen("SELECT gesprek FROM spreker WHERE id = ?", [.int(Int64(s))]).first { try herindexeer(g.tekst("gesprek")) }
        }
    }
    /// Alinea's aan een andere spreker toewijzen; zonder spreker komt er een nieuwe bij. Wie Krisp aanwees blijft bewaard.
    public func wijsToe(_ alineas: [Int], aan spreker: Int?) throws {
        guard let a = alineas.first, let g = try db.rijen("SELECT gesprek FROM alinea WHERE id = ?", [.int(Int64(a))]).first?.tekst("gesprek") else { return }
        try db.transactie {
            var naar = spreker.map(Int64.init)
            if let s = spreker { guard try !db.rijen("SELECT 1 FROM spreker WHERE id = ? AND gesprek = ?", [.int(Int64(s)), .tekst(g)]).isEmpty else { throw Fout("Deze spreker hoort bij een ander gesprek.") } }
            else {
                let er = try db.rijen("SELECT label, volgorde FROM spreker WHERE gesprek = ?", [.tekst(g)])
                let label = "Speaker \((er.compactMap { Namen.nummer($0.tekst("label")) }.max() ?? 0) + 1)"
                try db.uitvoeren("INSERT INTO spreker (gesprek, label, naam, volgorde) VALUES (?,?,?,?)", [.tekst(g), .tekst(label), .tekst(label), .int(Int64((er.map { $0.int("volgorde") }.max() ?? -1) + 1))])
                naar = try laatsteId()
            }
            // De stemafdrukken van wie er stukken bij of af kreeg kloppen niet meer.
            try db.uitvoeren("DELETE FROM stem WHERE spreker = ?", [.int(naar!)])
            for i in alineas { try db.uitvoeren("DELETE FROM stem WHERE spreker = (SELECT spreker FROM alinea WHERE id = ?)", [.int(Int64(i))]) }
            for i in alineas { try db.uitvoeren("UPDATE alinea SET spreker_bron = coalesce(spreker_bron, spreker), spreker = ? WHERE id = ? AND gesprek = ?", [.int(naar!), .int(Int64(i)), .tekst(g)]) }
        }
    }
    /// Namen uit het hele archief, de meest voorkomende eerst.
    public func bekendeNamen() throws -> [String] {
        try db.rijen("SELECT naam FROM spreker GROUP BY naam ORDER BY count(DISTINCT gesprek) DESC, naam COLLATE NOCASE").map { $0.tekst("naam") }.filter { Namen.nummer($0) == nil }
    }
    /// De oorspronkelijke tekst blijft bewaard.
    public func verbeter(alinea: Int, _ tekst: String) throws {
        let t = tekst.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
        try db.transactie {
            try db.uitvoeren("UPDATE alinea SET origineel = coalesce(origineel, tekst), tekst = ? WHERE id = ? AND tekst <> ?", [.tekst(t), .int(Int64(alinea)), .tekst(t)])
            try db.uitvoeren("UPDATE zoek SET tekst = ? WHERE alinea = ?", [.tekst(t), .int(Int64(alinea))])
        }
    }
    public func zetKlaar(_ actie: Int, _ klaar: Bool) throws { try db.uitvoeren("UPDATE actie SET klaar = ? WHERE id = ?", [.int(klaar ? 1 : 0), .int(Int64(actie))]) }
    public func zetAudioduur(_ id: String, _ s: Double) throws { try db.uitvoeren("UPDATE gesprek SET audio_duur = ? WHERE id = ?", [.real(s), .tekst(id)]) }

    public func transcriptTekst(_ id: String) throws -> String {
        let i = try inhoud(id), namen = Dictionary(uniqueKeysWithValues: i.personen.flatMap { p in p.sprekers.map { ($0, p.naam) } })
        return i.alineas.map { "[\(Tijd.kort($0.start))] \($0.spreker.flatMap { namen[$0] } ?? "Onbekend")\n\($0.tekst)" }.joined(separator: "\n\n")
    }
}

public enum Tijd {
    public static func kort(_ s: Double) -> String {
        guard s.isFinite else { return "0:00" }
        let t = Int(max(0, s)), u = t / 3600, m = t % 3600 / 60
        return u > 0 ? String(format: "%d:%02d:%02d", u, m, t % 60) : String(format: "%d:%02d", m, t % 60)
    }
    public static func duur(_ s: Double) -> String { s < 60 ? "\(Int(s)) sec" : s < 3600 ? "\(Int((s / 60).rounded())) min" : { let m = Int((s / 60).rounded()); return m % 60 == 0 ? "\(m / 60) uur" : "\(m / 60) u \(m % 60) min" }() }
}

extension Array where Element: Hashable {
    func ontdubbeld() -> [Element] { var g = Set<Element>(); return filter { g.insert($0).inserted } }
}
