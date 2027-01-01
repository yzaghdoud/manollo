import CryptoKit
import Foundation

/// Wat Claude mag lezen. Staat in de kluis zelf, dus alleen te wijzigen als die open is.
public struct Claudetoegang: Codable, Sendable, Equatable {
    public enum Stand: Int, Sendable, CaseIterable { case uit, lezen, ordenen }
    public var aan = false
    /// Mag Claude ook mappen, titels, sprekers, notulen en acties bijwerken? Telt alleen als `aan` ook waar is.
    public var ordenen = false
    public var stand: Stand { get { !aan ? .uit : ordenen ? .ordenen : .lezen } set { aan = newValue != .uit; ordenen = newValue == .ordenen } }
    /// Mappen die Claude nooit te zien krijgt, ook niet in een telling.
    public var dicht: Set<Int> = []
    public var zonderMapDicht = false
    /// Dictaten staan hier los van: die leest Claude alleen als dit apart aanstaat.
    public var dictaten = false
    public init() {}
    /// Een kluis van voor versie 0.6 kent `ordenen` nog niet; dan is het alleen lezen.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        aan = try c.decode(Bool.self, forKey: .aan); ordenen = try c.decodeIfPresent(Bool.self, forKey: .ordenen) ?? false
        dicht = try c.decodeIfPresent(Set<Int>.self, forKey: .dicht) ?? []; zonderMapDicht = try c.decodeIfPresent(Bool.self, forKey: .zonderMapDicht) ?? false
        dictaten = try c.decodeIfPresent(Bool.self, forKey: .dictaten) ?? false
    }
}
public struct Claudelezing: Codable, Sendable, Hashable { public let op: Date, wat: String }

/// De antwoorden voor Claude, zo kort mogelijk, want elk woord kost tokens. Wijzigen staat in Ordenen.swift en Bijwerken.swift.
extension Archief {
    public var claude: Claudetoegang {
        (try? db.rijen("SELECT waarde FROM instelling WHERE sleutel = 'claude'").first?.tekstOfNil("waarde")).flatMap { $0 }.flatMap { try? JSONDecoder().decode(Claudetoegang.self, from: Data($0.utf8)) } ?? .init()
    }
    public func zetClaude(_ c: Claudetoegang) throws { try zet("claude", c) }
    /// De laatste honderd keer dat Claude iets las, nieuwste eerst.
    public var claudeLezingen: [Claudelezing] {
        (try? db.rijen("SELECT waarde FROM instelling WHERE sleutel = 'claude_log'").first?.tekstOfNil("waarde")).flatMap { $0 }.flatMap { try? JSONDecoder().decode([Claudelezing].self, from: Data($0.utf8)) } ?? []
    }
    private func zet<T: Encodable>(_ k: String, _ v: T) throws {
        try db.uitvoeren("INSERT INTO instelling (sleutel, waarde) VALUES (?, ?) ON CONFLICT (sleutel) DO UPDATE SET waarde = excluded.waarde", [.tekst(k), .tekst(String(decoding: try JSONEncoder().encode(v), as: UTF8.self))])
    }

    public struct Claudevraag: Codable, Sendable {
        public struct Deel: Codable, Sendable { public var map: String, gesprekken: [String]; public init(map: String, gesprekken: [String]) { self.map = map; self.gesprekken = gesprekken } }
        public struct Titel: Codable, Sendable { public var id, titel: String; public init(id: String, titel: String) { self.id = id; self.titel = titel } }
        public struct Wie: Codable, Sendable { public var spreker, naam: String; public init(spreker: String, naam: String) { self.spreker = spreker; self.naam = naam } }
        public struct Taak: Codable, Sendable { public var id, tekst, eigenaar: String?, klaar: Bool?; public init(id: String? = nil, tekst: String? = nil, eigenaar: String? = nil, klaar: Bool? = nil) { self.id = id; self.tekst = tekst; self.eigenaar = eigenaar; self.klaar = klaar } }
        public var vraag, map, persoon, van, tot, id, deel, woorden, na, naam, opdracht, tekst: String?
        public var max: Int?, klaar, zonder_map: Bool?, indeling: [Deel]?, titels: [Titel]?, sprekers: [Wie]?, acties: [Taak]?
        public init() {}
    }
    public static let wijzigt: Set<String> = ["map_maken", "map_hernoemen", "indelen", "titels_zetten", "sprekers_noemen", "notule_zetten", "acties_toevoegen", "acties_bijwerken"]
    /// Waarom iets niet mag in deze stand, of nil als het wel mag.
    public static func weigering(_ gereedschap: String, _ s: Claudetoegang.Stand) -> String? {
        if s == .uit { return "Claude mag niet meelezen. De gebruiker kan dit aanzetten in Manollo, menu Kluis, Claude." }
        if s == .lezen, wijzigt.contains(gereedschap) { return "Er is niets gewijzigd: Claude mag nu alleen lezen. De gebruiker kan wijzigen aanzetten in Manollo, menu Kluis, Claude, met de stand Lezen en ordenen." }
        return nil
    }
    public func voorClaude(_ gereedschap: String, _ v: Claudevraag) throws -> String {
        let c = claude
        if let n = Self.weigering(gereedschap, c.stand) { throw Fout(n) }
        let uit: (String, String)
        switch gereedschap {
        case "zoek": uit = try zoekVoor(v, c)
        case "lees": uit = try leesVoor(v, c)
        case "acties": uit = try actiesVoor(v, c)
        case "mappen": uit = try mappenlijst(c)
        case "dictaten": uit = try dictatenVoor(v, c)
        case "map_maken": uit = try maakMapVoor(v, c)
        case "map_hernoemen": uit = try hernoemMapVoor(v, c)
        case "indelen": uit = try deelInVoor(v, c)
        case "titels_zetten": uit = try titelsVoor(v, c)
        case "sprekers_noemen": uit = try sprekersVoor(v, c)
        case "notule_zetten": uit = try notuleVoor(v, c)
        case "acties_toevoegen": uit = try actiesErbijVoor(v, c)
        case "acties_bijwerken": uit = try actiesBijVoor(v, c)
        default: throw Fout("Onbekend: \(gereedschap)")
        }
        try zet("claude_log", Array(([Claudelezing(op: .now, wat: uit.1)] + claudeLezingen).prefix(100)))
        return uit.0
    }

    // MARK: Bouwstenen

    /// Kort en blijvend kenmerk van een gesprek.
    static func kort(_ id: String) -> String { SHA256.hash(data: Data(id.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined() }
    func open(_ c: Claudetoegang) -> String {
        "g.verwijderd IS NULL" + (c.dicht.isEmpty ? "" : " AND NOT EXISTS (SELECT 1 FROM gesprek_map x WHERE x.gesprek = g.id AND x.map IN (\(c.dicht.map(String.init).joined(separator: ","))))")
            + (c.zonderMapDicht ? " AND EXISTS (SELECT 1 FROM gesprek_map x WHERE x.gesprek = g.id)" : "")
    }
    static func plat(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
    private static func datum(_ s: String?, eind: Bool = false) throws -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(s.prefix(10))) else { throw Fout("Gebruik datums als 2026-12-31.") }
        return eind ? Calendar.current.date(byAdding: .day, value: 1, to: d) : d
    }
    /// De gesprekken die Claude mag zien en die bij de filters passen, nieuwste eerst.
    func past(_ v: Claudevraag, _ c: Claudetoegang) throws -> [Gesprek] {
        let mag = Set(try db.rijen("SELECT g.id FROM gesprek g WHERE \(open(c))").map { $0.tekst("id") })
        let van = try Self.datum(v.van), tot = try Self.datum(v.tot, eind: true)
        var inMap: Set<String>?
        if let m = v.map.map(Self.plat), !m.isEmpty {
            let k = try mappen().filter { !c.dicht.contains($0.id) }, goed = k.contains { Self.plat($0.naam) == m } ? k.filter { Self.plat($0.naam) == m } : k.filter { Self.plat($0.naam).contains(m) }
            guard !goed.isEmpty else { throw Fout("Geen map met die naam. Mappen: \(k.map(\.naam).joined(separator: "; "))") }
            guard v.zonder_map != true else { throw Fout("Kies map of zonder_map, niet allebei.") }
            inMap = Set(try goed.flatMap { f in try db.rijen("SELECT gesprek FROM gesprek_map WHERE map = ?", [.int(Int64(f.id))]).map { $0.tekst("gesprek") } })
        }
        let wie = v.persoon.map(Self.plat) ?? ""
        if v.zonder_map == true, c.zonderMapDicht { throw Fout("De gebruiker heeft gesprekken zonder map afgeschermd.") }
        return try gesprekken(v.zonder_map == true ? .zonderMap : .alles).filter { g in
            mag.contains(g.id) && (inMap?.contains(g.id) ?? true) && (van.map { g.start >= $0 } ?? true) && (tot.map { g.start < $0 } ?? true)
                && (wie.isEmpty || g.sprekers.contains { Self.plat($0).contains(wie) })
        }
    }
    private func regel(_ g: Gesprek) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "nl_NL"); f.dateFormat = "d-M-yy HH:mm"
        let w = g.sprekers.prefix(4).joined(separator: ", "), meer = g.sprekers.count - 4 + g.zonderNaam
        return "\(Self.kort(g.id)) \(f.string(from: g.start)) \(Int((g.duur / 60).rounded()))m \(g.titel)\(g.map.map { " [\($0)]" } ?? "")\(w.isEmpty ? "" : " " + w)\(g.sprekers.count > 4 ? " +\(meer)" : "")"
    }
    private func vind(_ id: String?, _ c: Claudetoegang) throws -> Gesprek {
        guard let id = id?.trimmingCharacters(in: .whitespaces).lowercased(), !id.isEmpty else { throw Fout("Geef het id uit zoek.") }
        guard let g = try past(.init(), c).first(where: { Self.kort($0.id) == id }) else { throw Fout("Geen gesprek met id \(id). Gebruik eerst zoek.") }
        return g
    }
    /// Voor een wijziging moet het id naar precies één gesprek wijzen.
    func enig(_ id: String?, _ c: Claudetoegang) throws -> Gesprek {
        let g = try vind(id, c)
        guard try past(.init(), c).filter({ Self.kort($0.id) == Self.kort(g.id) }).count == 1 else { throw Fout("Dit id is niet uniek. Laat de gebruiker dit zelf doen. Er is niets gewijzigd.") }
        return g
    }
    static func knip(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let p = s.prefix(n); return (p.lastIndex { $0 == " " || $0 == "\n" }.map { String(p[..<$0]) } ?? String(p)) + "…"
    }
    private static func secs(_ s: String?) -> Double { (s ?? "").split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 } }
    private static let vul: Set<String> = ["de", "het", "een", "en", "of", "van", "voor", "met", "over", "in", "op", "aan", "bij", "te", "is", "was", "zijn", "er", "wat", "wie", "waar", "wanneer", "hoe", "welke", "heeft", "hebben", "we", "ik", "ze", "hij", "dat", "die", "dit", "niet", "wordt", "worden", "gezegd", "besproken"]
    private static func woorden(_ s: String) -> [String] {
        let w = s.split { !($0.isLetter || $0.isNumber) }.map(String.init), k = w.filter { $0.count > 1 && !vul.contains(plat($0)) }
        return k.isEmpty ? w : k
    }

    // MARK: Dictaten

    private func dictatenVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        guard c.dictaten else { throw Fout("Claude mag de dictaten niet lezen. De gebruiker kan dit apart aanzetten in Manollo, Instellingen, Claude.") }
        let van = try Self.datum(v.van), tot = try Self.datum(v.tot, eind: true), w = Self.woorden(v.vraag ?? "").map(Self.plat), max = min(Swift.max(v.max ?? 10, 1), 50)
        let l = try dictaten().filter { d in (van.map { d.op >= $0 } ?? true) && (tot.map { d.op < $0 } ?? true) && (w.isEmpty || { let t = Self.plat(d.tekst); return w.allSatisfy(t.contains) }()) }
        let f = DateFormatter(); f.locale = Locale(identifier: "nl_NL"); f.dateFormat = "d-M-yy HH:mm"
        var uit = l.prefix(max).map { "\(f.string(from: $0.op)) \(Self.knip($0.tekst, l.count == 1 ? 6000 : 600))" }
        if l.count > max { uit.append("(nog \(l.count - max), maak de periode of de vraag kleiner)") }
        return (l.isEmpty ? "Geen dictaten gevonden." : uit.joined(separator: "\n"), w.isEmpty ? "Dictaten bekeken" : "Dictaten doorzocht op \(v.vraag ?? "")")
    }

    // MARK: Zoek

    private func zoekVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let alle = try past(v, c), w = Self.woorden(v.vraag ?? ""), max = min(Swift.max(v.max ?? 8, 1), w.isEmpty ? 100 : 25)
        let na = (v.na ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard !w.isEmpty else {
            // Verder na een gesprek, niet na een aantal: wat intussen is ingedeeld verschuift de lijst dan niet.
            var rest = alle[...]
            if !na.isEmpty { let g = try vind(na, c); rest = alle[(alle.firstIndex { ($0.start, $0.id) < (g.start, g.id) } ?? alle.count)...] }
            var uit = rest.prefix(max).map(regel)
            if rest.count > max { uit.append("(nog \(rest.count - max), verder met na=\(Self.kort(rest.prefix(max).last!.id)))") } else if !na.isEmpty { uit.append("(einde)") }
            if [v.map, v.persoon, v.van, v.tot, v.na].allSatisfy({ ($0 ?? "").isEmpty }), v.zonder_map != true { uit.append("Mappen: " + (try mappenVoor(c)).filter { $0.aantal > 0 }.map { "\($0.naam) \($0.aantal)" }.joined(separator: "; ")) }
            return (alle.isEmpty ? "Niets gevonden." : uit.joined(separator: "\n"), "Lijst van gesprekken bekeken")
        }
        let bij = Dictionary(uniqueKeysWithValues: alle.map { ($0.id, $0) })
        struct Raak { var punten = 0.0, stuk: [(Double, String)] = [], woorden = Set<String>() }
        var raak: [String: Raak] = [:]
        // Per woord zoeken: wie de meeste verschillende woorden raakt staat bovenaan, ook als ze niet in dezelfde zin vallen.
        for x in w.prefix(8) {
            for r in try db.rijen("SELECT z.gesprek, bm25(zoek) AS p FROM zoek z WHERE zoek MATCH ? ORDER BY p LIMIT 4000", [.tekst("\"\(x)\"*")]) where bij[r.tekst("gesprek")] != nil {
                var k = raak[r.tekst("gesprek")] ?? .init()
                if k.woorden.insert(x).inserted { k.punten += 10 }
                k.punten += min(-r.real("p"), 8) * 0.05; raak[r.tekst("gesprek")] = k
            }
        }
        var goed = raak.sorted { ($0.value.punten, bij[$0.key]!.start, $0.key) > ($1.value.punten, bij[$1.key]!.start, $1.key) }
        if !na.isEmpty { guard let k = goed.firstIndex(where: { Self.kort($0.key) == na }) else { throw Fout("Verder zoeken kan niet vanaf \(na). Zoek opnieuw zonder na.") }; goed.removeFirst(k + 1); if goed.isEmpty { return ("(einde)", "Gezocht op \(v.vraag ?? "")") } }
        guard !goed.isEmpty else { return ("Niets gevonden. Probeer andere woorden.", "Gezocht op \(v.vraag ?? "")") }
        var uit: [String] = []
        for (id, k) in goed.prefix(max) {
            uit.append(regel(bij[id]!))
            let zin = k.woorden.map { "\"\($0)\"*" }.joined(separator: " OR ")
            let n = try namen(id)[id] ?? [:]
            for r in try db.rijen("SELECT z.soort, a.start, s.naam, snippet(zoek, 0, '', '', '…', 16) AS f FROM zoek z LEFT JOIN alinea a ON a.id = z.alinea AND z.soort = 'transcript' LEFT JOIN spreker s ON s.id = a.spreker WHERE zoek MATCH ? AND z.gesprek = ? AND z.soort <> 'titel' ORDER BY bm25(zoek) LIMIT 2", [.tekst(zin), .tekst(id)]) {
                let t = Namen.vul(r.tekst("f"), n).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "**", with: "")
                uit.append("  " + (r.realOfNil("start").map { "\(Tijd.kort($0)) \(Self.voornaam(r.tekst("naam"))): " } ?? "") + t)
            }
        }
        if goed.count > max { uit.append("(nog \(goed.count - max), beste eerst, verder met na=\(Self.kort(goed[max - 1].key)))") }
        return (uit.joined(separator: "\n"), "Gezocht op \(v.vraag ?? "")")
    }
    private static func voornaam(_ s: String) -> String { Namen.nummer(s) != nil ? Namen.toon(s) : s.split(separator: " ").first.map(String.init) ?? s }

    // MARK: Lees

    private func leesVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let g = try vind(v.id, c), i = try inhoud(g.id)
        let tokens = i.alineas.reduce(0) { $0 + $1.tekst.count + 12 } / 4
        // Dezelfde spreker achter elkaar is één beurt. Voornamen volstaan, tenzij er twee dezelfde zijn.
        let namen = Dictionary(uniqueKeysWithValues: i.personen.flatMap { p in p.sprekers.map { ($0, p.naam) } })
        let voor = Dictionary(grouping: Set(namen.values), by: Self.voornaam)
        func wie(_ s: Int?) -> String { guard let n = s.flatMap({ namen[$0] }) else { return "?" }; return voor[Self.voornaam(n)]?.count == 1 ? Self.voornaam(n) : n }
        var beurten: [(start: Double, wie: String, tekst: String)] = []
        for a in i.alineas { let w = wie(a.spreker); if let l = beurten.last, l.wie == w, l.tekst.count < 900 { beurten[beurten.count - 1].tekst += " " + a.tekst } else { beurten.append((a.start, w, a.tekst)) } }
        func toon(_ b: (start: Double, wie: String, tekst: String)) -> String { "\(Tijd.kort(b.start)) \(b.wie): \(b.tekst)" }
        let kop = regel(g)

        if let z = v.woorden.map(Self.woorden), !z.isEmpty {
            let k = z.map(Self.plat), raak = beurten.indices.filter { n in let w = Self.plat(beurten[n].tekst).split { !($0.isLetter || $0.isNumber) }; return k.contains { x in w.contains { $0.hasPrefix(x) } } }
            guard !raak.isEmpty else { return (kop + "\nDeze woorden komen niet voor in het transcript.", "\(g.titel): gezocht in transcript") }
            var uit = [kop], vorige = -1, lang = 0
            for n in Set(raak.flatMap { [$0 - 1, $0, $0 + 1] }).sorted() where beurten.indices.contains(n) {
                let r = (vorige >= 0 && n > vorige + 1 ? "…\n" : "") + toon((beurten[n].start, beurten[n].wie, Self.knip(beurten[n].tekst, raak.contains(n) ? 700 : 160)))
                lang += r.count; if lang > 6000 { uit.append("… meer vanaf \(Tijd.kort(beurten[n].start))"); break }
                uit.append(r); vorige = n
            }
            return (uit.joined(separator: "\n"), "\(g.titel): gezocht in transcript")
        }
        switch v.deel ?? "kort" {
        case "transcript":
            guard !beurten.isEmpty else { return (kop + "\nGeen transcript.", "\(g.titel): transcript") }
            let b = Self.secs(v.van), eerst = beurten.firstIndex { $0.start >= b - 0.5 } ?? beurten.count
            var uit = eerst == 0 ? [kop] : [], lang = 0, n = eerst
            while n < beurten.count, lang < 6000 { let r = toon(beurten[n]); uit.append(r); lang += r.count; n += 1 }
            uit.append(n < beurten.count ? "(verder met van=\(Tijd.kort(beurten[n].start)), nog ca. \(beurten[n...].reduce(0) { $0 + $1.tekst.count } / 4) tokens)" : "(einde)")
            return (uit.joined(separator: "\n"), "\(g.titel): transcript vanaf \(Tijd.kort(b))")
        case "notities":
            let t = [i.notule.isEmpty ? "" : "Notule van Claude:\n" + i.notule, i.samenvatting?.tekst ?? "", i.notities, i.eigenNotities.isEmpty ? "" : "Eigen notities:\n" + i.eigenNotities].filter { !$0.isEmpty }.joined(separator: "\n").replacingOccurrences(of: "**", with: "")
            return (kop + "\n" + (t.isEmpty ? "Geen notities. Transcript: ca. \(tokens) tokens." : Self.knip(t, 8000)), "\(g.titel): notities")
        case "kort":
            var uit = [kop]
            if let v = i.samenvatting, i.kernpunten.isEmpty, i.notities.isEmpty { uit.append("Samenvatting, door de Mac gemaakt; kijk feiten na met deel=transcript:"); uit.append(v.kort); uit += v.punten.map { "- " + Self.knip($0, 300) } }
            else if !i.kernpunten.isEmpty { uit += i.kernpunten.map { "- " + Self.knip($0, 300) } }
            else if !i.notities.isEmpty { uit.append(Self.knip(i.notities.replacingOccurrences(of: "**", with: ""), 1400)) }
            else if !beurten.isEmpty { uit.append("Nog geen notities. Begin van het gesprek:"); uit.append(Self.knip(beurten.prefix(8).map(toon).joined(separator: "\n"), 900)) }
            if !i.notule.isEmpty { uit.append("(er is al een notule van Claude: deel=notities)") }
            let open = i.acties.filter { !$0.klaar }
            if !open.isEmpty { uit.append("Open acties:"); uit += open.prefix(12).map { "- " + (c.ordenen ? Self.actiekenmerk($0.id) + " " : "") + Self.actie($0) } }
            uit.append("(transcript: \(beurten.isEmpty ? "geen" : "ca. \(tokens) tokens, zoek gericht met woorden"))")
            return (uit.joined(separator: "\n"), "\(g.titel): kort")
        default: throw Fout("deel is kort, notities of transcript.")
        }
    }
    private static func actie(_ a: Actie) -> String { a.rest != nil || (a.eigenaar ?? "").isEmpty ? a.titel : "\(a.eigenaar!): \(a.titel)" }

    // MARK: Acties

    private func actiesVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        var f = v; f.persoon = nil
        let g = Dictionary(uniqueKeysWithValues: try past(f, c).map { ($0.id, $0) }), wie = v.persoon.map(Self.plat) ?? "", max = min(Swift.max(v.max ?? 25, 1), 80)
        let a = try acties().filter { g[$0.gesprek] != nil && $0.klaar == (v.klaar ?? false) && (wie.isEmpty || Self.plat(($0.eigenaar ?? "") + " " + ($0.rest == nil ? "" : $0.titel)).contains(wie)) }
        guard !a.isEmpty else { return ("Geen acties gevonden.", "Acties bekeken") }
        var uit: [String] = [], laatste = ""
        for x in a.prefix(max) {
            if x.gesprek != laatste { laatste = x.gesprek; let d = DateFormatter(); d.dateFormat = "d-M-yy"; uit.append("\(Self.kort(x.gesprek)) \(d.string(from: x.start)) \(x.gesprekTitel)") }
            uit.append("- " + (c.ordenen ? Self.actiekenmerk(x.id) + " " : "") + Self.knip(Self.actie(x), 220))
        }
        if a.count > max { uit.append("(\(max) van \(a.count), nieuwste eerst)") }
        return (uit.joined(separator: "\n"), "Acties bekeken")
    }
}
