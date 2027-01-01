import Foundation

/// Een stuk tekst van één spreker, zoals een spraakmodel het teruggaf. Spreker 0 is onbekend.
public struct Uitschriftstuk: Codable, Hashable, Sendable {
    public let start: Double, eind: Double, spreker: Int, tekst: String
    /// Het begin van elk woord in `tekst`.
    public let tijden: [Double]
    public init(start: Double, eind: Double, spreker: Int, tekst: String, tijden: [Double]) { self.start = start; self.eind = eind; self.spreker = spreker; self.tekst = tekst; self.tijden = tijden }
}
/// Een versie van het transcript: die van Krisp, of een die op deze Mac is gemaakt.
public struct Uitschrift: Identifiable, Hashable, Sendable {
    public static let krisp = "krisp"
    public var id: String { model }
    public let model: String, gemaakt: Date, rekentijd: Double, actief: Bool, stukken: [Uitschriftstuk]
}

extension Archief {
    private struct Bewaard: Codable { let start: Double, spreker: Int?, bron: Int?, tekst: String, origineel: String? }

    private func huidigeStand(_ id: String) throws -> [Bewaard] {
        try db.rijen("SELECT start, spreker, spreker_bron, tekst, origineel FROM alinea WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)])
            .map { .init(start: $0.real("start"), spreker: $0.intOfNil("spreker"), bron: $0.intOfNil("spreker_bron"), tekst: $0.tekst("tekst"), origineel: $0.tekstOfNil("origineel")) }
    }
    private func tekst<T: Encodable>(_ x: T) throws -> String { String(decoding: try JSONEncoder().encode(x), as: UTF8.self) }
    private func stand(_ r: Rij) throws -> [Bewaard]? { try r.tekstOfNil("stand").map { try JSONDecoder().decode([Bewaard].self, from: Data($0.utf8)) } }

    /// Alle versies, die van Krisp eerst. De tekst van Krisp komt zoals Krisp hem gaf, zonder je verbeteringen.
    public func uitschriften(_ id: String) throws -> [Uitschrift] {
        let r = try db.rijen("SELECT model, gemaakt, rekentijd, stukken, stand, actief FROM uitschrift WHERE gesprek = ? ORDER BY gemaakt", [.tekst(id)])
        let duur = try db.rijen("SELECT duur FROM gesprek WHERE id = ?", [.tekst(id)]).first?.real("duur") ?? 0
        let eigenActief = r.contains { $0.bool("actief") && $0.tekst("model") != Uitschrift.krisp }
        let k = try r.first { $0.tekst("model") == Uitschrift.krisp }.flatMap(stand) ?? (eigenActief ? [] : huidigeStand(id))
        var uit: [Uitschrift] = []
        if !k.isEmpty {
            uit.append(.init(model: Uitschrift.krisp, gemaakt: .distantPast, rekentijd: 0, actief: !eigenActief, stukken: k.enumerated().map { n, a in
                let t = a.origineel ?? a.tekst, e = max(a.start + 0.5, n + 1 < k.count ? k[n + 1].start : duur), w = t.split(whereSeparator: \.isWhitespace), l = Double(w.reduce(0) { $0 + $1.count + 1 })
                // Krisp geeft alleen het begin van een alinea; de woorden verdelen we over de tijd.
                var p = a.start; let tijden = w.map { x in defer { p += (e - a.start) * Double(x.count + 1) / max(1, l) }; return p }
                return .init(start: a.start, eind: e, spreker: a.bron ?? a.spreker ?? 0, tekst: w.joined(separator: " "), tijden: tijden)
            }))
        }
        for x in r where x.tekst("model") != Uitschrift.krisp {
            uit.append(.init(model: x.tekst("model"), gemaakt: Date(timeIntervalSince1970: x.real("gemaakt")), rekentijd: x.real("rekentijd"), actief: x.bool("actief"), stukken: try JSONDecoder().decode([Uitschriftstuk].self, from: Data(x.tekst("stukken").utf8))))
        }
        return uit
    }

    /// Bewaart een nieuwe versie naast wat er al is. Het transcript dat je ziet verandert pas met `gebruik`.
    public func bewaar(_ id: String, model: String, rekentijd: Double, _ stukken: [Uitschriftstuk]) throws {
        guard model != Uitschrift.krisp else { return }
        // Van de versie die in gebruik is, blijven het transcript en je verbeteringen staan.
        try db.uitvoeren("INSERT INTO uitschrift (gesprek, model, gemaakt, rekentijd, stukken) SELECT id, ?, ?, ?, ? FROM gesprek WHERE id = ? ON CONFLICT (gesprek, model) DO UPDATE SET gemaakt = excluded.gemaakt, rekentijd = excluded.rekentijd, stukken = excluded.stukken, stand = CASE WHEN actief = 1 THEN stand END",
            [.tekst(model), .real(Date().timeIntervalSince1970), .real(rekentijd), .tekst(try tekst(stukken)), .tekst(id)])
    }

    /// Wisselt naar een andere versie. Die van nu blijft bewaard, met de verbeteringen die je erin deed.
    public func gebruik(_ id: String, model: String) throws {
        let r = try db.rijen("SELECT model, stukken, stand, actief FROM uitschrift WHERE gesprek = ?", [.tekst(id)])
        let nu = r.first { $0.bool("actief") }?.tekst("model") ?? Uitschrift.krisp
        guard nu != model else { return }
        guard let doel = r.first(where: { $0.tekst("model") == model }) else { throw Fout("Deze versie van het transcript bestaat niet.") }
        let oud = try huidigeStand(id), w = Woordenlijst(try woorden())
        // De woordenlijst zet namen en termen recht. Wat het model verstond, blijft bewaard.
        let vers = try stand(doel) == nil ? try JSONDecoder().decode([Uitschriftstuk].self, from: Data(doel.tekst("stukken").utf8)) : [], teksten = vers.map { w.verbeter($0.tekst, gewoon: gewoon) }
        try db.transactie {
            try db.uitvoeren("INSERT INTO uitschrift (gesprek, model, gemaakt, stand) VALUES (?, ?, 0, ?) ON CONFLICT (gesprek, model) DO UPDATE SET stand = excluded.stand, actief = 0", [.tekst(id), .tekst(nu), .tekst(try tekst(oud))])
            try db.uitvoeren("UPDATE uitschrift SET actief = (model = ?) WHERE gesprek = ?", [.tekst(model), .tekst(id)])
            let nieuw: [Bewaard]
            if let s = try stand(doel) { nieuw = s } else {
                let wie = try koppel(vers, oud, id)
                nieuw = zip(vers, teksten).map { .init(start: $0.start, spreker: wie[$0.spreker], bron: nil, tekst: $1, origineel: $1 == $0.tekst ? nil : $0.tekst) }
            }
            try db.uitvoeren("DELETE FROM zoek WHERE gesprek = ? AND soort = 'transcript'", [.tekst(id)])
            try db.uitvoeren("DELETE FROM alinea WHERE gesprek = ?", [.tekst(id)])
            func getal(_ i: Int?) -> SQLWaarde { i.map { .int(Int64($0)) } ?? .null }
            for (n, a) in nieuw.enumerated() {
                try db.uitvoeren("INSERT INTO alinea (gesprek, volgorde, start, spreker, spreker_bron, tekst, origineel) VALUES (?,?,?,?,?,?,?)",
                    [.tekst(id), .int(Int64(n)), .real(a.start), getal(a.spreker), getal(a.bron), .tekst(a.tekst), a.origineel.map { .tekst($0) } ?? .null])
                try index(a.tekst, id, "transcript", alinea: laatsteId())
            }
            // Wie wat zei is veranderd, dus de stemmen worden opnieuw beluisterd.
            try db.uitvoeren("DELETE FROM stem WHERE spreker IN (SELECT id FROM spreker WHERE gesprek = ?)", [.tekst(id)])
            // Met een eigen transcript mist er niets meer.
            if !nieuw.isEmpty, model != Uitschrift.krisp, let g = try db.rijen("SELECT meldingen FROM gesprek WHERE id = ?", [.tekst(id)]).first {
                try db.uitvoeren("UPDATE gesprek SET meldingen = ? WHERE id = ?", [.tekst(json(lijst(g.tekst("meldingen")).filter { !$0.lowercased().contains("transcript") })), .tekst(id)])
            }
        }
    }

    /// Van de nummers van het model naar de sprekers die er al zijn: wie het meest op dezelfde momenten sprak. Zo blijven namen staan.
    private func koppel(_ s: [Uitschriftstuk], _ oud: [Bewaard], _ id: String) throws -> [Int: Int] {
        var samen: [Int: [Int: Double]] = [:], tijd: [Int: Double] = [:], n = 0
        for x in s where x.spreker > 0 {
            tijd[x.spreker, default: 0] += x.eind - x.start
            while n + 1 < oud.count, oud[n + 1].start <= x.start { n += 1 }
            var k = n
            while k < oud.count, oud[k].start < x.eind {
                let o = min(x.eind, k + 1 < oud.count ? oud[k + 1].start : x.eind) - max(x.start, oud[k].start)
                if o > 0, let w = oud[k].spreker { samen[x.spreker, default: [:]][w, default: 0] += o }
                k += 1
            }
        }
        var uit: [Int: Int] = [:], bezet = Set<Int>()
        for (a, b, o) in samen.flatMap({ a, v in v.map { (a, $0.key, $0.value) } }).sorted(by: { $0.2 == $1.2 ? ($0.0, $0.1) < ($1.0, $1.1) : $0.2 > $1.2 }) where uit[a] == nil && !bezet.contains(b) && o > (tijd[a] ?? 0) * 0.3 { uit[a] = b; bezet.insert(b) }
        let er = try db.rijen("SELECT label, volgorde FROM spreker WHERE gesprek = ?", [.tekst(id)])
        var nummer = er.compactMap { Namen.nummer($0.tekst("label")) }.max() ?? 0, volg = (er.map { $0.int("volgorde") }.max() ?? -1)
        for a in tijd.keys.sorted() where uit[a] == nil {
            nummer += 1; volg += 1
            try db.uitvoeren("INSERT INTO spreker (gesprek, label, naam, volgorde) VALUES (?,?,?,?)", [.tekst(id), .tekst("Speaker \(nummer)"), .tekst("Speaker \(nummer)"), .int(Int64(volg))])
            uit[a] = Int(try laatsteId() as Int64)
        }
        return uit
    }
}
