import Foundation

/// Eén ding dat Claude veranderde, met hoe het was en hoe het werd.
public struct Claudewijziging: Identifiable, Sendable, Hashable {
    public enum Stand: Int, Sendable { case actief, terug, gebleven }
    public let id: Int, op: Date, wat: String, oud: String, nieuw: String, stand: Stand
}
/// Alles wat Claude voor één opdracht deed.
public struct Claudereeks: Identifiable, Sendable, Hashable {
    public let id: Int, naam: String, stappen: [Claudewijziging]
    public var op: Date { stappen.last?.op ?? .distantPast }
    public var actief: Int { stappen.filter { $0.stand == .actief }.count }
}

/// Mappen maken, hernoemen en gesprekken indelen door Claude. Verwijderen kan hier bewust niet.
extension Archief {
    static let hooguit = 200
    enum Soort: String { case plaats, mapNieuw = "map_nieuw", mapNaam = "map_naam", titel, spreker, notule, actieNieuw = "actie_nieuw", eigenaar = "actie_eigenaar", klaar = "actie_klaar" }
    private struct Plek1: Codable, Equatable { var map: Int, auto: Bool }
    private struct Stand1: Codable { var plekken: [Plek1], geordend: Bool }

    // MARK: Opvragen

    /// De mappen die Claude mag zien, met alleen de gesprekken die Claude mag zien geteld.
    func mappenVoor(_ c: Claudetoegang) throws -> [Map] {
        let n = Dictionary(uniqueKeysWithValues: try db.rijen("SELECT m.map, count(*) AS n FROM gesprek_map m JOIN gesprek g ON g.id = m.gesprek WHERE \(open(c)) GROUP BY m.map").map { ($0.int("map"), $0.int("n")) })
        return try mappen().filter { !c.dicht.contains($0.id) }.map { Map(id: $0.id, naam: $0.naam, aantal: n[$0.id] ?? 0) }
    }
    func mappenlijst(_ c: Claudetoegang) throws -> (String, String) {
        let m = try mappenVoor(c)
        var uit = m.map { "\($0.naam): \($0.aantal)" }; if m.isEmpty { uit.append("Er zijn nog geen mappen.") }
        uit.append(c.zonderMapDicht ? "Gesprekken zonder map mag je niet zien." : "Zonder map: \(try db.rijen("SELECT count(*) AS n FROM gesprek g WHERE \(open(c)) AND NOT EXISTS (SELECT 1 FROM gesprek_map m WHERE m.gesprek = g.id)").first?.int("n") ?? 0)")
        return (uit.joined(separator: "\n"), "Mappen bekeken")
    }

    // MARK: Wijzigen

    private static func schoon(_ n: String?) throws -> String {
        let s = (n ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !s.isEmpty else { throw Fout("Geef de map een naam.") }
        guard s.count <= 80, !s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Fout("Kies een kortere naam, tot 80 tekens.") }
        return s
    }
    private func map(_ naam: String, _ c: Claudetoegang) throws -> Map? {
        let m = try mappen().filter { Self.plat($0.naam) == Self.plat(naam) }, mag = m.filter { !c.dicht.contains($0.id) }
        if mag.isEmpty, !m.isEmpty { throw Fout("De naam \(naam) kan niet. Kies een andere.") }
        return mag.first
    }
    /// Een groep waarvan alle mappen zijn afgeschermd, blijft dat ook voor nieuwe mappen.
    private func groepDicht(_ naam: String, _ c: Claudetoegang, behalve: Int? = nil) throws -> Bool {
        guard let g = Map.groep(naam) else { return false }
        let m = try mappen().filter { $0.groep.map(Self.plat) == Self.plat(g) && $0.id != behalve }
        return !m.isEmpty && m.allSatisfy { c.dicht.contains($0.id) }
    }
    func erfAfscherming(_ id: Int, _ naam: String) throws { var c = claude; if !c.dicht.contains(id), try groepDicht(naam, c, behalve: id) { c.dicht.insert(id); try zetClaude(c) } }

    /// Dezelfde opdracht is één reeks, ook als Claude er langer over doet.
    func reeks(_ v: Claudevraag) throws -> (Int, String) {
        let naam = String((v.opdracht ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)), nu = Date().timeIntervalSince1970
        let l = naam.isEmpty ? try db.rijen("SELECT reeks, naam FROM claude_wijziging WHERE stand = 0 AND op > ? ORDER BY id DESC LIMIT 1", [.real(nu - 1800)])
            : try db.rijen("SELECT reeks, naam FROM claude_wijziging WHERE stand = 0 AND naam = ? COLLATE NOCASE AND op > ? ORDER BY id DESC LIMIT 1", [.tekst(naam), .real(nu - 43200)])
        if let r = l.first { return (r.int("reeks"), r.tekst("naam")) }
        return ((try db.rijen("SELECT max(reeks) AS n FROM claude_wijziging").first?.int("n") ?? 0) + 1, naam.isEmpty ? "Wijzigingen door Claude" : naam)
    }
    func noteer(_ r: (Int, String), _ s: Soort, _ doel: String, _ oud: String, _ nieuw: String, _ toonOud: String, _ toonNieuw: String, gesprek: String? = nil, wat: String? = nil) throws {
        try db.uitvoeren("INSERT INTO claude_wijziging (reeks, naam, op, soort, doel, oud, nieuw, toon_oud, toon_nieuw, gesprek, wat) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
            [.int(Int64(r.0)), .tekst(r.1), .real(Date().timeIntervalSince1970), .tekst(s.rawValue), .tekst(doel), .tekst(oud), .tekst(nieuw), .tekst(toonOud), .tekst(toonNieuw), gesprek.map { .tekst($0) } ?? .null, wat.map { .tekst($0) } ?? .null])
    }

    func maakMapVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let n = try Self.schoon(v.naam)
        return try db.transactie {
            if let m = try map(n, c) { return ("De map \(m.naam) bestond al.", "Map \(m.naam) bestond al") }
            guard try !groepDicht(n, c) else { throw Fout("De naam \(n) kan niet. Kies een andere.") }
            let r = try reeks(v)
            try db.uitvoeren("INSERT INTO map (naam) VALUES (?)", [.tekst(n)]); let id = try laatsteId()
            try noteer(r, .mapNieuw, String(id), "", n, "", n)
            return ("De map \(n) is gemaakt.", "Map \(n) gemaakt")
        }
    }
    func hernoemMapVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let n = try Self.schoon(v.naam)
        return try db.transactie {
            guard let m = try map(try Self.schoon(v.map), c) else { throw Fout("Er is geen map met de naam \(v.map ?? ""). Vraag de namen op met mappen.") }
            if let b = try map(n, c), b.id != m.id { return ("De map \(b.naam) bestaat al. Er is niets hernoemd.", "Map \(b.naam) bestond al") }
            if m.naam == n { return ("De map heet al zo.", "Map \(n) heette al zo") }
            guard try !groepDicht(n, c, behalve: m.id) else { throw Fout("De naam \(n) kan niet. Kies een andere.") }
            let r = try reeks(v)
            try db.uitvoeren("UPDATE map SET naam = ? WHERE id = ?", [.tekst(n), .int(Int64(m.id))])
            try noteer(r, .mapNaam, String(m.id), m.naam, n, m.naam, n)
            return ("De map \(m.naam) heet nu \(n).", "Map \(m.naam) hernoemd naar \(n)")
        }
    }

    private func stand(_ id: String) throws -> Stand1 {
        let r = try db.rijen("SELECT g.geordend, gm.map, gm.auto FROM gesprek g LEFT JOIN gesprek_map gm ON gm.gesprek = g.id WHERE g.id = ? ORDER BY gm.map", [.tekst(id)])
        return .init(plekken: r.compactMap { x in x.intOfNil("map").map { .init(map: $0, auto: x.bool("auto")) } }, geordend: r.first?.bool("geordend") ?? false)
    }
    private func zet(_ id: String, _ s: Stand1) throws {
        try db.uitvoeren("DELETE FROM gesprek_map WHERE gesprek = ?", [.tekst(id)])
        for p in s.plekken { try db.uitvoeren("INSERT INTO gesprek_map (gesprek, map, auto) VALUES (?, ?, ?)", [.tekst(id), .int(Int64(p.map)), .int(p.auto ? 1 : 0)]) }
        try db.uitvoeren("UPDATE gesprek SET geordend = ? WHERE id = ?", [.int(s.geordend ? 1 : 0), .tekst(id)])
    }
    func codeer<T: Encodable>(_ v: T) throws -> String { String(decoding: try JSONEncoder().encode(v), as: UTF8.self) }

    func deelInVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let delen = v.indeling ?? [], n = delen.reduce(0) { $0 + $1.gesprekken.count }
        guard n > 0 else { throw Fout("Geef bij indeling per map de id's van de gesprekken.") }
        guard n <= Self.hooguit else { throw Fout("Hooguit \(Self.hooguit) gesprekken per keer. Er is niets gewijzigd.") }
        return try db.transactie {
            let bij = Dictionary(grouping: try past(.init(), c), by: { Self.kort($0.id) }), r = try reeks(v)
            var uit: [String] = [], gelukt = 0, mis = 0, gehad = Set<String>()
            for d in delen {
                let naam = d.map.trimmingCharacters(in: .whitespacesAndNewlines)
                var doel: Map?, nee: String?
                if !naam.isEmpty { do { doel = try map(naam, c); if doel == nil { nee = "deze map bestaat niet, maak hem eerst" } } catch { nee = "deze map kan niet" } }
                uit.append((naam.isEmpty ? "Zonder map" : doel?.naam ?? naam) + ":")
                for ruw in d.gesprekken {
                    let id = ruw.trimmingCharacters(in: .whitespaces).lowercased()
                    func zeg(_ t: String, goed: Bool) { uit.append("\(id) \(t)"); if goed { gelukt += 1 } else { mis += 1 } }
                    if let nee { zeg("MISLUKT: \(nee)", goed: false); continue }
                    guard let g = bij[id] else { zeg("MISLUKT: niet gevonden", goed: false); continue }
                    guard g.count == 1 else { zeg("MISLUKT: id is niet uniek, laat de gebruiker dit gesprek zelf verplaatsen", goed: false); continue }
                    guard gehad.insert(id).inserted else { zeg("MISLUKT: staat twee keer in deze opdracht", goed: false); continue }
                    let was = try stand(g[0].id), wordt = Stand1(plekken: doel.map { [.init(map: $0.id, auto: false)] } ?? [], geordend: true)
                    if was.plekken == wordt.plekken, was.geordend { zeg("stond er al", goed: true); continue }
                    try zet(g[0].id, wordt)
                    try noteer(r, .plaats, g[0].id, codeer(was), codeer(wordt), try plekNaam(was), try plekNaam(wordt), gesprek: g[0].id)
                    zeg("ok", goed: true)
                }
            }
            uit.append("\(gelukt) gelukt, \(mis) mislukt.")
            return (uit.joined(separator: "\n"), "\(gelukt) \(gelukt == 1 ? "gesprek" : "gesprekken") ingedeeld" + (mis > 0 ? ", \(mis) mislukt" : ""))
        }
    }
    private func plekNaam(_ s: Stand1) throws -> String {
        let n = try s.plekken.compactMap { try db.rijen("SELECT naam FROM map WHERE id = ?", [.int(Int64($0.map))]).first?.tekst("naam") }
        return n.isEmpty ? "Zonder map" : n.joined(separator: ", ")
    }

    // MARK: Logboek en terugdraaien

    public func claudeReeksen(hooguit: Int = 50) throws -> [Claudereeks] {
        let r = try db.rijen("SELECT w.*, g.titel FROM claude_wijziging w LEFT JOIN gesprek g ON g.id = w.doel AND w.soort = 'plaats' WHERE reeks IN (SELECT DISTINCT reeks FROM claude_wijziging ORDER BY reeks DESC LIMIT ?) ORDER BY w.id", [.int(Int64(hooguit))])
        return Dictionary(grouping: r) { $0.int("reeks") }.map { k, l in
            Claudereeks(id: k, naam: l[0].tekst("naam"), stappen: l.map { x in
                let wat = switch Soort(rawValue: x.tekst("soort")) { case .plaats: x.tekstOfNil("titel") ?? "Verwijderd gesprek"; case .mapNieuw: "Nieuwe map"; case .mapNaam: "Map hernoemd"; default: x.tekstOfNil("wat") ?? "Verwijderd gesprek" }
                return .init(id: x.int("id"), op: Date(timeIntervalSince1970: x.real("op")), wat: wat, oud: x.tekst("toon_oud"), nieuw: x.tekst("toon_nieuw"), stand: .init(rawValue: x.int("stand")) ?? .actief)
            })
        }.sorted { ($0.op, $0.id) > ($1.op, $1.id) }
    }

    /// Draait een hele reeks terug, de laatste stap eerst. Wat daarna door jou is gewijzigd, blijft staan.
    @discardableResult public func draaiTerug(reeks: Int) throws -> (terug: Int, gebleven: Int) {
        try db.transactie {
            var terug = 0, gebleven = 0
            let bestaat = Set(try db.rijen("SELECT id FROM map WHERE verwijderd = 0").map { $0.int("id") })
            for w in try db.rijen("SELECT * FROM claude_wijziging WHERE reeks = ? AND stand = 0 ORDER BY id DESC", [.int(Int64(reeks))]) {
                let doel = w.tekst("doel"), oud = w.tekst("oud"), nieuw = w.tekst("nieuw"); var goed = false
                switch Soort(rawValue: w.tekst("soort")) {
                case .plaats:
                    let was = try JSONDecoder().decode(Stand1.self, from: Data(oud.utf8)), werd = try JSONDecoder().decode(Stand1.self, from: Data(nieuw.utf8))
                    goed = try !db.rijen("SELECT 1 FROM gesprek WHERE id = ?", [.tekst(doel)]).isEmpty && stand(doel).plekken == werd.plekken && was.plekken.allSatisfy { bestaat.contains($0.map) }
                    if goed { try zet(doel, was) }
                case .mapNaam:
                    let m = try mappen(); goed = m.contains { String($0.id) == doel && $0.naam == nieuw } && !m.contains { String($0.id) != doel && Self.plat($0.naam) == Self.plat(oud) }
                    if goed { try db.uitvoeren("UPDATE map SET naam = ? WHERE id = ?", [.tekst(oud), .tekst(doel)]) }
                case .mapNieuw:
                    // Alleen als er niets meer in staat, ook niet in de prullenbak, en de naam nog van Claude is.
                    goed = try db.rijen("SELECT 1 FROM gesprek_map WHERE map = ?", [.tekst(doel)]).isEmpty && mappen().contains { String($0.id) == doel && $0.naam == nieuw }
                    if goed { try db.uitvoeren("UPDATE map SET verwijderd = 1 WHERE id = ?", [.tekst(doel)]) }
                case .titel:
                    goed = try db.rijen("SELECT titel FROM gesprek WHERE id = ?", [.tekst(doel)]).first?.tekst("titel") == nieuw
                    if goed { try schrijfTitel(doel, oud) }
                case .spreker:
                    let s = try db.rijen("SELECT gesprek, naam FROM spreker WHERE id = ?", [.tekst(doel)]).first; goed = s?.tekst("naam") == nieuw
                    if goed, let s { try db.uitvoeren("UPDATE spreker SET naam = ? WHERE id = ?", [.tekst(oud), .tekst(doel)]); try herindexeer(s.tekst("gesprek")) }
                case .notule:
                    goed = try notule(doel) == nieuw
                    if goed { try schrijfNotule(doel, oud) }
                case .actieNieuw, .eigenaar, .klaar:
                    guard let id = Int(doel), let a = try actiestand(id) else { break }
                    if Soort(rawValue: w.tekst("soort")) == .klaar {
                        goed = a.stand.klaar == (nieuw == "1")
                        if goed { var s = a.stand; s.klaar = oud == "1"; try schrijfActie(id, s, a.gesprek) }
                    } else {
                        let werd = try JSONDecoder().decode(Actiestand.self, from: Data(nieuw.utf8))
                        if Soort(rawValue: w.tekst("soort")) == .eigenaar {
                            goed = a.stand.eigenaar == werd.eigenaar && a.stand.titel == werd.titel
                            if goed { var s = try JSONDecoder().decode(Actiestand.self, from: Data(oud.utf8)); s.klaar = a.stand.klaar; try schrijfActie(id, s, a.gesprek) }
                        } else {
                            // Heb jij een actie van Claude afgevinkt, dan is hij van jou en blijft hij staan.
                            goed = a.claude && a.stand == werd
                            if goed { try db.uitvoeren("DELETE FROM actie WHERE id = ?", [.int(Int64(id))]); try herindexeer(a.gesprek) }
                        }
                    }
                case nil: break
                }
                try db.uitvoeren("UPDATE claude_wijziging SET stand = ? WHERE id = ?", [.int(goed ? 1 : 2), .int(Int64(w.int("id")))])
                if goed { terug += 1 } else { gebleven += 1 }
            }
            return (terug, gebleven)
        }
    }
}
