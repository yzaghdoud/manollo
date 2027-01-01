import Foundation

/// Titels, sprekers, notulen en acties bijwerken door Claude. Eigen notities, notities uit Krisp en de tekst van het transcript blijven altijd zoals ze zijn.
extension Archief {
    struct Actiestand: Codable, Equatable { var titel: String, eigenaar: String?, klaar = false }

    // MARK: Bouwstenen

    private static func regel(_ s: String?, _ n: Int, leeg: String) throws -> String {
        let t = (s ?? "").components(separatedBy: .controlCharacters).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !t.isEmpty else { throw Fout(leeg) }
        guard t.count <= n else { throw Fout("te lang, hooguit \(n) tekens") }
        return t
    }
    /// Een naam die jij of Claude aan een genummerde spreker gaf kan nog veranderen. Zo verandert hij in de tekst mee.
    func metSprekercodes(_ id: String, _ tekst: String) throws -> String {
        let wie = try db.rijen("SELECT label, naam FROM spreker WHERE gesprek = ?", [.tekst(id)]).compactMap { r in Namen.nummer(r.tekst("label")).map { ($0, Namen.toon(r.tekst("naam"))) } }.sorted { $0.1.count > $1.1.count }
        return wie.reduce(tekst) { u, w in u.replacingOccurrences(of: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w.1) + "(?![\\p{L}\\p{N}])", with: "{{Speaker_\(w.0)}}", options: .regularExpression) }
    }
    /// Hoe een eigenaar in de kluis staat: als spreker van dit gesprek als het er een is, anders gewoon de naam.
    private func eigenaar(_ id: String, _ naam: String) throws -> String? {
        guard !naam.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let n = try Self.regel(naam, 80, leeg: "geef een naam")
        for s in try db.rijen("SELECT label, naam FROM spreker WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)]) where Namen.nummer(s.tekst("label")) != nil {
            if Self.plat(Namen.toon(s.tekst("naam"))) == Self.plat(n) { return s.tekst("label") }
        }
        return n
    }
    private func toonEigenaar(_ id: String, _ e: String?) throws -> String { try e.map { Namen.toon(try namen(id)[id]?[Namen.sleutel($0)] ?? $0) } ?? "niemand" }
    private func toon(_ id: String, _ t: String, _ n: Int = 160) throws -> String { Self.knip(Namen.vul(t, try namen(id)[id] ?? [:]).split(whereSeparator: \.isWhitespace).joined(separator: " "), n) }
    private static func telling(_ goed: Int, _ mis: Int) -> String { "\(goed) gelukt, \(mis) mislukt." }

    func schrijfTitel(_ id: String, _ t: String) throws {
        try db.uitvoeren("UPDATE gesprek SET titel = ? WHERE id = ?", [.tekst(t), .tekst(id)])
        try db.uitvoeren("DELETE FROM zoek WHERE gesprek = ? AND soort = 'titel'", [.tekst(id)]); try index(t, id, "titel")
    }
    func notule(_ id: String) throws -> String? { try db.rijen("SELECT notule FROM gesprek WHERE id = ?", [.tekst(id)]).first?.tekst("notule") }
    func schrijfNotule(_ id: String, _ t: String) throws { try db.uitvoeren("UPDATE gesprek SET notule = ? WHERE id = ?", [.tekst(t), .tekst(id)]); try herindexeer(id) }
    /// Haalt de notule van Claude weg. Alleen jij kunt dit, in de app.
    public func wisNotule(_ id: String) throws { try db.transactie { try schrijfNotule(id, "") } }
    func actiestand(_ id: Int) throws -> (gesprek: String, stand: Actiestand, claude: Bool)? {
        try db.rijen("SELECT gesprek, titel, eigenaar, klaar, claude FROM actie WHERE id = ?", [.int(Int64(id))]).first.map { ($0.tekst("gesprek"), .init(titel: $0.tekst("titel"), eigenaar: $0.tekstOfNil("eigenaar"), klaar: $0.bool("klaar")), $0.bool("claude")) }
    }
    func schrijfActie(_ id: Int, _ s: Actiestand, _ gesprek: String) throws {
        try db.uitvoeren("UPDATE actie SET titel = ?, eigenaar = ?, klaar = ? WHERE id = ?", [.tekst(s.titel), s.eigenaar.map { .tekst($0) } ?? .null, .int(s.klaar ? 1 : 0), .int(Int64(id))]); try herindexeer(gesprek)
    }

    // MARK: Titels

    func titelsVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let l = v.titels ?? []
        guard !l.isEmpty, l.count <= 50 else { throw Fout(l.isEmpty ? "Geef bij titels per gesprek het id en de titel." : "Hooguit 50 titels per keer. Er is niets gewijzigd.") }
        return try db.transactie {
            let bij = Dictionary(grouping: try past(.init(), c), by: { Self.kort($0.id) }), r = try reeks(v)
            var uit: [String] = [], goed = 0, mis = 0
            for t in l {
                let k = t.id.trimmingCharacters(in: .whitespaces).lowercased()
                do {
                    guard let g = bij[k] else { throw Fout("niet gevonden") }
                    guard g.count == 1 else { throw Fout("id is niet uniek, laat de gebruiker dit zelf doen") }
                    let n = try Self.regel(t.titel, 120, leeg: "geef een titel"), was = try db.rijen("SELECT titel FROM gesprek WHERE id = ?", [.tekst(g[0].id)]).first?.tekst("titel") ?? ""
                    if was == n { uit.append("\(k) heette al zo") } else {
                        try schrijfTitel(g[0].id, n); try noteer(r, .titel, g[0].id, was, n, was, n, gesprek: g[0].id, wat: "Titel"); uit.append("\(k) ok")
                    }
                    goed += 1
                } catch let f as Fout { mis += 1; uit.append("\(k) MISLUKT: \(f.localizedDescription)") }
            }
            return ((uit + [Self.telling(goed, mis)]).joined(separator: "\n"), "\(goed) \(goed == 1 ? "titel" : "titels") aangepast")
        }
    }

    // MARK: Sprekers

    func sprekersVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let l = v.sprekers ?? []
        guard !l.isEmpty, l.count <= 50 else { throw Fout("Geef bij sprekers per spreker het nummer en de naam, hooguit 50.") }
        return try db.transactie {
            let g = try enig(v.id, c), r = try reeks(v); var uit: [String] = [], goed = 0, mis = 0
            for x in l {
                do {
                    let n = try Self.regel(x.naam, 80, leeg: "geef een naam"), er = try db.rijen("SELECT id, naam FROM spreker WHERE gesprek = ? ORDER BY volgorde", [.tekst(g.id)])
                    guard Namen.nummer(n) == nil, !n.contains("{"), !n.contains("}") else { throw Fout("dit is geen naam") }
                    let s = x.spreker.trimmingCharacters(in: .whitespaces)
                    guard let nr = Namen.nummer(s) ?? Int(s), let wie = er.first(where: { Namen.nummer($0.tekst("naam")) == nr }) else {
                        // Wie al een naam heeft, verandert alleen de gebruiker.
                        if er.contains(where: { Self.plat($0.tekst("naam")) == Self.plat(s) }) || er.contains(where: { Self.plat($0.tekst("naam")).hasPrefix(Self.plat(s) + " ") }) { throw Fout("deze spreker heeft al een naam, die wijzigt alleen de gebruiker") }
                        throw Fout("geen spreker zonder naam met dit nummer")
                    }
                    let zelfde = er.first { $0.int("id") != wie.int("id") && $0.tekst("naam").lowercased() == n.lowercased() }?.tekst("naam"), naam = zelfde ?? n, was = wie.tekst("naam")
                    try db.uitvoeren("UPDATE spreker SET naam = ? WHERE id = ?", [.tekst(naam), .int(Int64(wie.int("id")))])
                    try noteer(r, .spreker, String(wie.int("id")), was, naam, Namen.toon(was), naam, gesprek: g.id, wat: "Spreker in \(g.titel)")
                    uit.append("\(Namen.toon(was)) heet nu \(naam)" + (zelfde == nil ? "" : ", samen met wie al zo heette")); goed += 1
                } catch let f as Fout { mis += 1; uit.append("\(x.spreker) MISLUKT: \(f.localizedDescription)") }
            }
            if goed > 0 { try herindexeer(g.id) }
            return ((uit + [Self.telling(goed, mis)]).joined(separator: "\n"), "\(g.titel): \(goed) \(goed == 1 ? "spreker" : "sprekers") een naam gegeven")
        }
    }

    // MARK: Notule

    func notuleVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let t = (v.tekst ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Fout("Geef de tekst van de notule.") }
        guard t.utf8.count <= 40000 else { throw Fout("Deze notule is te lang. Houd hem onder de 40.000 tekens. Er is niets gewijzigd.") }
        return try db.transactie {
            let g = try enig(v.id, c), was = try notule(g.id) ?? "", nieuw = try metSprekercodes(g.id, t)
            if was == nieuw { return ("Deze notule stond er al.", "\(g.titel): notule stond er al") }
            let r = try reeks(v); try schrijfNotule(g.id, nieuw)
            try noteer(r, .notule, g.id, was, nieuw, try toon(g.id, was), try toon(g.id, nieuw), gesprek: g.id, wat: "Notule bij \(g.titel)")
            return (was.isEmpty ? "De notule staat erbij. Eigen notities en transcript zijn niet gewijzigd." : "Je eerdere notule is vervangen. Eigen notities en transcript zijn niet gewijzigd.", "\(g.titel): notule \(was.isEmpty ? "toegevoegd" : "vervangen")")
        }
    }

    // MARK: Acties

    static func actiekenmerk(_ id: Int) -> String { "a\(id)" }

    func actiesErbijVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let l = v.acties ?? []
        guard !l.isEmpty, l.count <= 50 else { throw Fout("Geef bij acties per actie de tekst, hooguit 50 per keer.") }
        return try db.transactie {
            let g = try enig(v.id, c), r = try reeks(v); var uit: [String] = [], goed = 0, mis = 0, nieuw = 0
            var er = Set(try acties(gesprek: g.id).map { Self.plat($0.titel) }), plek = (try db.rijen("SELECT max(volgorde) AS n FROM actie WHERE gesprek = ?", [.tekst(g.id)]).first?.int("n") ?? 0) + 1
            for a in l {
                do {
                    let t = try Self.regel(a.tekst, 500, leeg: "geef de tekst van de actie")
                    guard er.insert(Self.plat(t)).inserted else { uit.append("stond er al: \(Self.knip(t, 60))"); goed += 1; continue }
                    let s = Actiestand(titel: try metSprekercodes(g.id, t), eigenaar: try eigenaar(g.id, a.eigenaar ?? ""))
                    try db.uitvoeren("INSERT INTO actie (gesprek, volgorde, titel, eigenaar, klaar, claude) VALUES (?,?,?,?,0,1)", [.tekst(g.id), .int(Int64(plek)), .tekst(s.titel), s.eigenaar.map { .tekst($0) } ?? .null])
                    let id = Int(try laatsteId()); plek += 1
                    try noteer(r, .actieNieuw, String(id), "", codeer(s), "", (s.eigenaar == nil ? "" : try toonEigenaar(g.id, s.eigenaar) + ": ") + Self.knip(t, 160), gesprek: g.id, wat: "Actie bij \(g.titel)")
                    uit.append("\(Self.actiekenmerk(id)) \(Self.knip(t, 60))"); goed += 1; nieuw += 1
                } catch let f as Fout { mis += 1; uit.append("MISLUKT: \(f.localizedDescription)") }
            }
            try herindexeer(g.id)
            return ((uit + [Self.telling(goed, mis)]).joined(separator: "\n"), "\(g.titel): \(nieuw) \(nieuw == 1 ? "actie" : "acties") toegevoegd")
        }
    }

    func actiesBijVoor(_ v: Claudevraag, _ c: Claudetoegang) throws -> (String, String) {
        let l = v.acties ?? []
        guard !l.isEmpty, l.count <= 100 else { throw Fout("Geef bij acties per actie het id, en eigenaar of klaar. Hooguit 100 per keer.") }
        return try db.transactie {
            let mag = Dictionary(uniqueKeysWithValues: try past(.init(), c).map { ($0.id, $0) }), r = try reeks(v); var uit: [String] = [], goed = 0, mis = 0
            for a in l {
                let k = (a.id ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                do {
                    guard k.hasPrefix("a"), let id = Int(k.dropFirst()), let x = try actiestand(id), mag[x.gesprek] != nil else { throw Fout("niet gevonden, vraag de id's op met acties") }
                    guard a.eigenaar != nil || a.klaar != nil else { throw Fout("geef eigenaar of klaar") }
                    var s = x.stand; let wat = try toon(x.gesprek, s.titel, 90)
                    if let e = a.eigenaar {
                        let n = try eigenaar(x.gesprek, e), was = s
                        if n != s.eigenaar {
                            s.titel = try metEigenaar(s, n, x.gesprek); s.eigenaar = n; try schrijfActie(id, s, x.gesprek)
                            try noteer(r, .eigenaar, String(id), codeer(was), codeer(s), try toonEigenaar(x.gesprek, was.eigenaar), try toonEigenaar(x.gesprek, n), gesprek: x.gesprek, wat: "Eigenaar van: \(wat)")
                        }
                    }
                    if let klaar = a.klaar, klaar != s.klaar {
                        s.klaar = klaar; try schrijfActie(id, s, x.gesprek)
                        try noteer(r, .klaar, String(id), klaar ? "0" : "1", klaar ? "1" : "0", klaar ? "open" : "klaar", klaar ? "klaar" : "open", gesprek: x.gesprek, wat: wat)
                    }
                    uit.append("\(k) \(s.klaar ? "klaar" : "open"), eigenaar \(try toonEigenaar(x.gesprek, s.eigenaar))"); goed += 1
                } catch let f as Fout { mis += 1; uit.append("\(k) MISLUKT: \(f.localizedDescription)") }
            }
            return ((uit + [Self.telling(goed, mis)]).joined(separator: "\n"), "\(goed) \(goed == 1 ? "actie" : "acties") bijgewerkt")
        }
    }
    /// Krisp zet de eigenaar voor in de tekst: "Femke om een zaal te regelen". Die naam gaat dan mee.
    private func metEigenaar(_ s: Actiestand, _ nieuw: String?, _ gesprek: String) throws -> String {
        guard let oud = s.eigenaar else { return s.titel }
        let n = try namen(gesprek)[gesprek] ?? [:]
        var rest: String?
        if let m = s.titel.prefixMatch(of: #/\{\{\s*([^{}]+?)\s*\}\}\s+/#), Namen.sleutel(String(m.1)) == Namen.sleutel(oud) { rest = String(s.titel[m.range.upperBound...]) }
        for k in [n[Namen.sleutel(oud)], oud].compactMap({ $0 }) where rest == nil && !k.isEmpty && s.titel.hasPrefix(k + " ") { rest = String(s.titel.dropFirst(k.count + 1)) }
        guard let rest, !rest.isEmpty else { return s.titel }
        guard let e = nieuw else { return rest.hasPrefix("to ") ? rest.dropFirst(3).prefix(1).uppercased() + rest.dropFirst(4) : rest.prefix(1).uppercased() + rest.dropFirst() }
        return (Namen.nummer(e) != nil ? "{{\(e)}}" : e) + " " + rest
    }
}
