import Foundation

/// Korte samenvatting die op deze Mac is gemaakt.
public struct Samenvatting: Codable, Hashable, Sendable {
    public var kort: String, punten: [String]
    public init(kort: String, punten: [String]) { self.kort = kort; self.punten = punten }
    init?(_ s: String, _ namen: [String: String]) {
        guard !s.isEmpty, let d = try? JSONDecoder().decode(Self.self, from: Data(s.utf8)) else { return nil }
        kort = Namen.vul(d.kort, namen); punten = d.punten.map { Namen.vul($0, namen) }
    }
    public var tekst: String { ([kort] + punten).joined(separator: "\n") }
}

extension Archief {
    /// Wel een transcript, maar geen notities of samenvatting; nieuwste eerst.
    public func nogSamenTeVatten() throws -> [String] {
        try db.rijen("SELECT id FROM gesprek g WHERE verwijderd IS NULL AND samenvatting = '' AND notities = '' AND kernpunten = '[]' AND EXISTS (SELECT 1 FROM alinea WHERE gesprek = g.id) ORDER BY start DESC").map { $0.tekst("id") }
    }
    /// Zonder samenvatting wordt hij gewist, en later opnieuw gemaakt.
    public func zetSamenvatting(_ id: String, _ s: Samenvatting?) throws {
        var t = ""
        if let s {
            t = String(decoding: try JSONEncoder().encode(Samenvatting(kort: metSprekercodes(id, s.kort), punten: s.punten.map { try metSprekercodes(id, $0) })), as: UTF8.self)
        }
        try db.transactie { try db.uitvoeren("UPDATE gesprek SET samenvatting = ? WHERE id = ?", [.tekst(t), .tekst(id)]); try herindexeer(id) }
    }
    /// Het hele gesprek in stukken die in het taalmodel passen, geknipt tussen twee beurten.
    public func samenvatstof(_ id: String, lengte: Int = 3200) throws -> [String] {
        let i = try inhoud(id), naam = Dictionary(uniqueKeysWithValues: i.personen.flatMap { p in p.sprekers.map { ($0, p.naam) } })
        var uit: [String] = [], nu = "", vorige: Int?
        for a in i.alineas {
            let r = a.spreker == vorige && !nu.isEmpty ? " " + a.tekst : (nu.isEmpty ? "" : "\n") + (a.spreker.flatMap { naam[$0] } ?? "Iemand") + ": " + a.tekst
            if nu.count + r.count > lengte, !nu.isEmpty { uit.append(nu); nu = (a.spreker.flatMap { naam[$0] } ?? "Iemand") + ": " + a.tekst } else { nu += r }
            vorige = a.spreker
        }
        if !nu.isEmpty { uit.append(nu) }
        return uit
    }

    // MARK: Controlevragen

    public func zetControle(_ ids: [String], _ aan: Bool) throws { try db.transactie { for i in ids { try db.uitvoeren("UPDATE gesprek SET controle = ?, nagekeken = CASE WHEN ? = 0 THEN 1 ELSE nagekeken END WHERE id = ?", [.int(aan ? 1 : 0), .int(aan ? 1 : 0), .tekst(i)]) } } }

    /// De mappen waar dit gesprek het meest op lijkt, beste eerst. Vergelijkt woorden en deelnemers met wat er al in elke map zit; woorden die overal voorkomen tellen nauwelijks.
    public func mapvoorstellen(_ id: String, hooguit: Int = 3) throws -> [Map] {
        let mappen = try mappen(); guard !mappen.isEmpty else { return [] }
        func tel(_ t: String, _ zwaar: Double, _ in_: inout [String: Double]) { for w in Titel.uiteen(t) where w.count > 2 { in_[w, default: 0] += zwaar } }
        let wie = Dictionary(grouping: try db.rijen("SELECT gesprek, naam FROM spreker")) { $0.tekst("gesprek") }.mapValues { $0.map { $0.tekst("naam") }.filter { Namen.nummer($0) == nil }.joined(separator: " ") }
        var per: [Int: [String: Double]] = [:], aantal: [Int: Double] = [:]
        for r in try db.rijen("SELECT g.id, g.titel, g.notities, g.kernpunten, g.samenvatting, gm.map FROM gesprek g JOIN gesprek_map gm ON gm.gesprek = g.id WHERE g.verwijderd IS NULL AND g.id <> ? AND gm.auto = 0", [.tekst(id)]) {
            let m = r.int("map"); aantal[m, default: 0] += 1
            tel(r.tekst("titel"), 3, &per[m, default: [:]]); tel(r.tekst("notities") + " " + r.tekst("kernpunten") + " " + r.tekst("samenvatting"), 1, &per[m, default: [:]]); tel(wie[r.tekst("id")] ?? "", 1, &per[m, default: [:]])
        }
        for m in mappen { tel(m.naam, 6 * max(1, aantal[m.id] ?? 1), &per[m.id, default: [:]]) }
        guard let g = try db.rijen("SELECT titel, notities, kernpunten, samenvatting FROM gesprek WHERE id = ?", [.tekst(id)]).first else { return [] }
        var dit: [String: Double] = [:]; tel(g.tekst("titel"), 3, &dit); tel(g.tekst("notities") + " " + g.tekst("kernpunten") + " " + g.tekst("samenvatting"), 1, &dit); tel(wie[id] ?? "", 2, &dit)
        // Woorden uit het gesprek zelf tellen licht mee, want daar zit veel gebabbel in.
        for a in try db.rijen("SELECT tekst FROM alinea WHERE gesprek = ?", [.tekst(id)]) { for w in Titel.uiteen(a.tekst("tekst")) where w.count > 3 && dit[w] == nil { dit[w] = 0.25 } }
        var inMappen: [String: Double] = [:]; for v in per.values { for w in v.keys { inMappen[w, default: 0] += 1 } }
        let n = Double(per.count)
        return mappen.compactMap { m -> (Map, Double)? in
            guard let v = per[m.id] else { return nil }
            let groot = max(1, aantal[m.id] ?? 1)
            // Hoe vaak een woord in deze map voorkomt, maal hoe bijzonder het is.
            let p = dit.reduce(0.0) { s, w in guard let k = v[w.key] else { return s }; return s + w.value * min(1, k / groot) * log((n + 1) / (inMappen[w.key]! + 0.5)) }
            return p > 0.3 ? (m, p) : nil
        }.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }.prefix(hooguit).map(\.0)
    }
}
