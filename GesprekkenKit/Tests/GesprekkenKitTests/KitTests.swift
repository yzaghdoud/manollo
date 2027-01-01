import Testing
import Foundation
import CryptoKit
@testable import GesprekkenKit

private func plek() throws -> Plek {
    let p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)"))
    try p.maakMappen(); return p
}
private let ww = "een lang testwachtwoord"

private func voorbeeld(_ plek: Plek, id: String = "0123abcd", bytes: Int = 200_000) throws -> Pakket {
    let naam = id + ".gspa", s = try AudioSchrijver(plek.postvak.appendingPathComponent(naam))
    try s.voegToe(Data("ID3".utf8) + Data(repeating: 7, count: bytes)); try s.sluit()
    var p = Pakket(bronId: id, titel: "Overleg gevel", start: Date(timeIntervalSince1970: 1_790_000_000), duur: 60)
    p.alineas = [.init(start: 3, spreker: "Speaker 1", tekst: "De gevelrenovatie begint in één keer."), .init(start: 9, spreker: "Samir", tekst: "Akkoord.")]
    p.notities = "### Key Points\n- Steiger"; p.acties = [.init(id: "a", titel: "Steiger regelen", eigenaar: nil, klaar: false)]
    p.mappen = [.init(id: "m1", naam: "Project A")]; p.tags = ["Bouw"]
    p.audio = .init(bestand: naam, sleutel: s.sleutel, lengte: s.lengte, uti: AudioSoort.uti(s.begin))
    return p
}

@Test func kluisMakenEnOpenen() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww)
    #expect(try Kluis.open(p, wachtwoord: ww) == n.master)
    #expect(try Kluis.open(p, herstelcode: n.herstelcode.lowercased()) == n.master)
    #expect(throws: Fout.self) { try Kluis.open(p, wachtwoord: "iets heel anders") }
    #expect(throws: Fout.self) { try Kluis.maak(p, wachtwoord: ww) }
    try Kluis.zetWachtwoord(p, master: n.master, nieuw: "nog een lang wachtwoord")
    #expect(throws: Fout.self) { try Kluis.open(p, wachtwoord: ww) }
    #expect(try Kluis.open(p, wachtwoord: "nog een lang wachtwoord") == n.master)
    let code = try Kluis.nieuweHerstelcode(p, master: n.master)
    #expect(throws: Fout.self) { try Kluis.open(p, herstelcode: n.herstelcode) }
    #expect(try Kluis.open(p, herstelcode: code) == n.master)
}

@Test(arguments: [0, 1, 65535, 65536, 65537, 131072, 300_001])
func audioHeenEnTerug(n: Int) throws {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bron = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
    let s = try AudioSchrijver(u); var i = 0
    while i < n { let e = min(n, i + 7001); try s.voegToe(bron.subdata(in: i..<e)); i = e }
    try s.sluit()
    let l = try AudioLezer(u, sleutel: s.sleutel)
    #expect(l.lengte == n); try l.controleer()
    #expect(try l.lees(vanaf: 0, aantal: n) == bron)
    if n > 70_000 { #expect(try l.lees(vanaf: 65_000, aantal: 2_000) == bron.subdata(in: 65_000..<67_000)) }
}

@Test func audioBeschadigd() throws {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let s = try AudioSchrijver(u); try s.voegToe(Data(repeating: 9, count: 150_000)); try s.sluit()
    let heel = try Data(contentsOf: u)
    #expect(heel.range(of: Data(repeating: 9, count: 32)) == nil)
    // Precies na een blok afgekapt, en één byte gewijzigd.
    try heel.prefix(22 + 65552).write(to: u)
    #expect(throws: Fout.self) { try AudioLezer(u, sleutel: s.sleutel).controleer() }
    var stuk = heel; stuk[70_000] ^= 1; try stuk.write(to: u)
    #expect(throws: Fout.self) { try AudioLezer(u, sleutel: s.sleutel).controleer() }
}

@Test func inleverenLezenZoeken() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww), ar = try Archief(pl, master: n.master)
    let sleutel = Data(base64Encoded: try KluisMeta.lees(pl.meta).postvak)!
    let p = try voorbeeld(pl)
    try Postvak.leverIn(p, plek: pl, openbaar: sleutel)
    let ruw = try Data(contentsOf: pl.postvak.appendingPathComponent("0123abcd.gsp"))
    #expect(ruw.range(of: Data("gevel".utf8)) == nil)
    let r = ar.verwerkPostvak()
    #expect(r.nieuw == 1 && r.fouten.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: pl.postvak.path).isEmpty)
    let g = try #require(try ar.gesprekken().first)
    #expect(g.sprekers == ["Samir"] && g.zonderNaam == 1 && g.heeftAudio && g.heeftTranscript)
    #expect(try ar.gesprekken(.map(try ar.mappen()[0].id)).count == 1)
    #expect(try ar.gesprekken(.zonderMap).isEmpty)
    #expect(try ar.zoek("een GEVELREN").first?.soort == .transcript)
    #expect(try ar.zoek("steiger").count == 2)
    #expect(try ar.zoek("\" OR *").isEmpty)
    let i = try ar.inhoud(g.id)
    try ar.verbeter(alinea: i.alineas[1].id, "Dat is goedgekeurd."); try ar.noem(i.personen[0].sprekers, "Henk"); try ar.hernoem(g.id, "Gevel zuid")
    #expect(try ar.zoek("goedgekeurd").count == 1 && ar.zoek("akkoord").isEmpty && ar.zoek("zuid").count == 1)
    #expect(try ar.audio(g.id)?.lezer.lengte == 200_003)
    // Nog een keer importeren verandert niets aan wat je zelf hebt aangepast.
    let weer = try voorbeeld(pl)
    try Postvak.leverIn(weer, plek: pl, openbaar: sleutel)
    #expect(ar.verwerkPostvak().fouten.isEmpty)
    #expect(try ar.gesprekken().map(\.titel) == ["Gevel zuid"])
    #expect(try ar.inhoud(g.id).personen[0].naam == "Henk")
    try ar.audio(g.id)?.lezer.controleer()
    #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: pl.binnen)) == ["0123abcd"])
    let db = try Data(contentsOf: pl.database)
    #expect(!db.starts(with: Data("SQLite format 3".utf8)) && db.range(of: Data("Gevel zuid".utf8)) == nil)
}

@Test func postvakWeigertVerkeerdeInhoud() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww), ar = try Archief(pl, master: n.master)
    let sleutel = Data(base64Encoded: try KluisMeta.lees(pl.meta).postvak)!
    try Postvak.leverIn(try voorbeeld(pl), plek: pl, openbaar: sleutel)
    // Omgewisseld bestand, en audio die ontbreekt.
    try FileManager.default.moveItem(at: pl.postvak.appendingPathComponent("0123abcd.gsp"), to: pl.postvak.appendingPathComponent("ander.gsp"))
    #expect(ar.verwerkPostvak().fouten.count == 1)
    var q = Pakket(bronId: "zonder", titel: "x", start: .now, duur: 1)
    q.audio = .init(bestand: "../../weg.gspa", sleutel: Data(count: 32), lengte: 1, uti: nil)
    try Postvak.leverIn(q, plek: pl, openbaar: sleutel)
    #expect(ar.verwerkPostvak().fouten.count == 2)
    #expect(try ar.gesprekken().isEmpty)
    #expect(throws: Fout.self) { try Postvak.leverIn(Pakket(bronId: "../x", titel: "", start: .now, duur: 0), plek: pl, openbaar: sleutel) }
}

@Test func verwisseldePostvaksleutelValtOp() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww)
    var m = try KluisMeta.lees(pl.meta)
    m.postvak = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    try JSONEncoder().encode(m).write(to: pl.meta)
    #expect(throws: Fout.self) { try Archief(pl, master: n.master) }
}

@Test func krispVormen() throws {
    let a = Krisp.transcript("**Henk | 00:03**\nEerste zin.\nTweede.\n\n**Speaker 2 | 01:02:03**\n\nLater.\n\n**00:00:09**\n\nZonder naam\n\n**Leeg | 00:10**\n\n")
    #expect(a == [.init(start: 3, spreker: "Henk", tekst: "Eerste zin.\nTweede."), .init(start: 3723, spreker: "Speaker 2", tekst: "Later."), .init(start: 9, spreker: "", tekst: "Zonder naam")])
    #expect(Krisp.actietitel("Samir Zandvoord to een afspraak inplannen. ", eigenaar: "Samir Zandvoord") == "Een afspraak inplannen.")
    let j = #"{"meeting_id":"01a2","name":"Sync","date":"2026-12-21T11:00:00+01:00","duration_seconds":647.877,"speakers":["A"],"tags":["X"],"meeting_notes":{"key_points":["Punt "],"action_items":[{"title":"A to bellen","completed":true,"assignee":"A"}]}}"#
    let p = try #require(Krisp.pakket(try JSONSerialization.jsonObject(with: Data(j.utf8)) as! [String: Any]))
    #expect(p.duur == 647.877 && p.kernpunten == ["Punt"] && p.acties == [.init(id: nil, titel: "Bellen", eigenaar: "A", klaar: true)] && p.tags == ["X"])
    #expect(Krisp.pakket(["meeting_id": "../x", "date": "2026-12-21T11:00:00+01:00"]) == nil)
    #expect(Krisp.lijktAfgekapt("tekst ... [5000 characters dropped, fetch the rest]", alineas: [], duur: 10))
}

@Test func sprekersNoemen() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww), sleutel = Data(base64Encoded: try KluisMeta.lees(pl.meta).postvak)!
    var ar: Archief? = try Archief(pl, master: n.master)
    var p = Pakket(bronId: "s1", titel: "Overleg", start: .now, duur: 100)
    p.alineas = [.init(start: 0, spreker: "Speaker 1", tekst: "Een"), .init(start: 10, spreker: "Speaker 1", tekst: "Twee"), .init(start: 40, spreker: "Femke", tekst: "Drie"), .init(start: 60, spreker: "Speaker 3", tekst: "Vier")]
    p.notities = "- {{Speaker_1}} belt {{Speaker_9}} en {{ Femke }}"
    p.acties = [.init(id: nil, titel: "{{Speaker_1}} om een zaal te regelen.", eigenaar: "Speaker 1", klaar: false), .init(id: nil, titel: "Femke om {{Speaker_1}} te bellen.", eigenaar: "Femke", klaar: false),
                .init(id: nil, titel: "{{Speaker_3}} to bellen.", eigenaar: "Speaker 3", klaar: false)]
    try Postvak.leverIn(p, plek: pl, openbaar: sleutel); #expect(ar!.verwerkPostvak().fouten.isEmpty)
    let g = try ar!.gesprekken()[0].id
    // Zoals een kluis van versie 1 eruitziet: geen extra kolom, codes in de zoekindex.
    ar = nil
    do {
        let db = try Database(pad: pl.database, sleutel: Kluis.databasesleutel(n.master))
        try db.uitvoeren("DROP TABLE stem"); try db.uitvoeren("DROP TABLE weg"); try db.uitvoeren("DROP TABLE uitschrift")
        for (t, k) in [("gesprek", "verwijderd"), ("gesprek", "nagekeken"), ("gesprek", "geordend"), ("gesprek", "samenvatting"), ("gesprek", "controle"), ("gesprek_map", "auto"), ("map", "verwijderd")] { try db.uitvoeren("ALTER TABLE \(t) DROP COLUMN \(k)") }
        try db.uitvoeren("DROP TABLE stem_nee"); try db.uitvoeren("ALTER TABLE alinea DROP COLUMN spreker_bron"); try db.uitvoeren("DELETE FROM instelling WHERE sleutel = 'index2'"); try db.uitvoeren("PRAGMA user_version = 1")
        try db.uitvoeren("UPDATE zoek SET tekst = (SELECT titel FROM actie WHERE volgorde = 0) WHERE soort = 'actie'")
    }
    let a = try Archief(pl, master: n.master)
    #expect(try a.zoek("zaal").count == 1 && !a.zoek("zaal")[0].fragment.contains("{{"))
    var i = try a.inhoud(g)
    #expect(i.personen.map(\.naam) == ["Spreker 1", "Femke", "Spreker 3"] && i.personen.map(\.bekend) == [false, true, false] && i.personen.map(\.tijd) == [40, 20, 40])
    #expect(i.notities == "- Spreker 1 belt Spreker 9 en Femke")
    #expect(i.acties.map(\.rest) == ["om een zaal te regelen.", "om Spreker 1 te bellen.", nil] && i.acties[2].titel == "Bellen." && i.acties[2].eigenaar == "Spreker 3")
    try a.noem(i.personen[0].sprekers, " Henk ")
    i = try a.inhoud(g)
    #expect(i.notities.hasPrefix("- Henk belt") && i.acties[0].titel == "Henk om een zaal te regelen." && i.acties[0].eigenaar == "Henk" && i.acties[1].titel == "Femke om Henk te bellen.")
    #expect(try a.zoek("henk").count == 3 && a.bekendeNamen() == ["Femke", "Henk"])
    #expect(try a.transcriptTekst(g).contains("[0:00] Henk"))
    // Dezelfde naam is dezelfde persoon; weghalen splitst ze weer.
    try a.noem(i.personen[2].sprekers, "henk"); i = try a.inhoud(g)
    #expect(i.personen.count == 2 && i.personen[0].sprekers.count == 2 && i.personen[0].tijd == 80)
    #expect(try a.gesprekken()[0].sprekers == ["Henk", "Femke"])
    try a.noem(i.personen[0].sprekers, nil); i = try a.inhoud(g)
    #expect(i.personen.map(\.naam) == ["Spreker 1", "Femke", "Spreker 3"] && i.personen.allSatisfy { !$0.aangepast })
    // Een alinea bij iemand anders zetten.
    try a.wijsToe([i.alineas[3].id], aan: i.personen[1].id); i = try a.inhoud(g)
    #expect(i.personen.map(\.naam) == ["Spreker 1", "Femke"] && i.personen[1].tijd == 60)
    try a.wijsToe([i.alineas[1].id], aan: nil); i = try a.inhoud(g)
    #expect(i.personen.last?.naam == "Spreker 4" && i.alineas[1].spreker == i.personen.last?.id)
    #expect(Namen.uitAdres("femke.koekstra@gemeente.nl") == "Femke Koekstra" && Tijd.duur(3600) == "1 uur" && Tijd.duur(4200) == "1 u 10 min")
}

/// Een kluis van versie 5 (app 0.3.1) met gesprekken erin gaat ongeschonden mee.
@Test func kluisVanVijfNaarZes() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww), sleutel = Data(base64Encoded: try KluisMeta.lees(pl.meta).postvak)!
    var ar: Archief? = try Archief(pl, master: n.master)
    for (b, x) in [("krisp", "k1"), ("opname", "o1")] {
        var p = Pakket(bronId: x, titel: "Overleg \(x)", start: .now, duur: 100); p.bron = b
        p.alineas = [.init(start: 0, spreker: "Speaker 1", tekst: "Eerste zin"), .init(start: 10, spreker: "Femke", tekst: "Tweede zin")]
        p.notities = b == "krisp" ? "- Notitie" : ""; p.acties = [.init(id: nil, titel: "Bellen", eigenaar: nil, klaar: false)]
        try Postvak.leverIn(p, plek: pl, openbaar: sleutel)
    }
    #expect(ar!.verwerkPostvak().fouten.isEmpty); let voor = try ar!.gesprekken().map(\.titel).sorted(); #expect(voor.count == 2); ar = nil
    do {
        let db = try Database(pad: pl.database, sleutel: Kluis.databasesleutel(n.master))
        for k in ["samenvatting", "controle"] { try db.uitvoeren("ALTER TABLE gesprek DROP COLUMN \(k)") }
        try db.uitvoeren("PRAGMA user_version = 5")
    }
    let a = try Archief(pl, master: n.master), g = try a.gesprekken()
    #expect(g.map(\.titel).sorted() == voor)
    for x in g { let i = try a.inhoud(x.id); #expect(i.alineas.count == 2 && i.acties.count == 1 && i.samenvatting == nil) }
    // Alleen wat je zelf opnam vraagt om nakijken, en alleen wat nog geen notities heeft krijgt een samenvatting.
    #expect(try a.gesprekken(.controle).map(\.titel) == ["Overleg o1"])
    #expect(try a.nogSamenTeVatten() == g.filter(\.eigen).map(\.id))
}

@Test func stemmenKiezen() throws {
    func v(_ a: Float, _ b: Float, _ c: Float = 0) -> [Float] { Vector.een([a, b, c, 0.2])! }
    let henk = BekendeStem(naam: "Henk", vector: v(1, 0), gesprekken: 2), karin = BekendeStem(naam: "Karin", vector: v(0, 1), gesprekken: 1)
    #expect(Stemkeuze.voorstel(v(1, 0.1), [henk, karin])?.naam == "Henk" && Stemkeuze.voorstel(v(1, 0.1), [henk, karin])?.zeker == true)
    #expect(Stemkeuze.voorstel(v(1, 1), [henk, karin]) == nil)
    #expect(Stemkeuze.voorstel(v(0, 0, 1), [henk, karin]) == nil && Stemkeuze.voorstel(v(1, 0), []) == nil)
    #expect(Stemkeuze.voorstel(v(1, 0.1), [henk, karin], niet: ["henk"]) == nil)
    // Twee schrijfwijzen van dezelfde persoon.
    let h2 = BekendeStem(naam: "Henk J", vector: v(1, 0.05), gesprekken: 5)
    #expect(Stemkeuze.voorstel(v(1, 0.1), [henk, h2, karin])?.naam == "Henk J")
    let s = Stemkeuze.stukken([(0, 3), (10, 34), (40, 45)])
    #expect(s.count == 4 && s.map(\.duur).reduce(0, +) < 29 && s.allSatisfy { $0.duur >= 3 && $0.duur <= 10 })
}

@Test func stemmenInDeKluis() throws {
    let pl = try plek(), n = try Kluis.maak(pl, wachtwoord: ww), a = try Archief(pl, master: n.master), sleutel = Data(base64Encoded: try KluisMeta.lees(pl.meta).postvak)!
    for i in 0..<3 {
        var p = Pakket(bronId: "g\(i)", titel: "G\(i)", start: .now.addingTimeInterval(Double(-i) * 1000), duur: 60)
        p.alineas = [.init(start: 0, spreker: i == 1 ? "Henk" : "Speaker 1", tekst: "a"), .init(start: 30, spreker: "Speaker 2", tekst: "b")]
        try Postvak.leverIn(p, plek: pl, openbaar: sleutel)
    }
    #expect(a.verwerkPostvak().nieuw == 3 && a.stemmenAan)
    func zet(_ g: Int, _ s: String, _ v: [Float]) throws {
        try a.db.uitvoeren("INSERT OR REPLACE INTO stem SELECT s.id, ?, 30, ? FROM spreker s JOIN gesprek g ON g.id = s.gesprek WHERE g.bron_id = ? AND s.label = ?", [.blob(Vector.een(v)!.withUnsafeBytes { Data($0) }), .tekst(Stemherkenner.model), .tekst("g\(g)"), .tekst(s)])
    }
    try zet(0, "Speaker 1", [1, 0.1, 0]); try zet(0, "Speaker 2", [1, 0.5, 0]); try zet(1, "Henk", [1, 0, 0]); try zet(1, "Speaker 2", [0, 1, 0]); try zet(2, "Speaker 1", [0, 1, 0.1])
    let g = try a.gesprekken(), i0 = try a.inhoud(g[0].id), i1 = try a.inhoud(g[1].id), i2 = try a.inhoud(g[2].id)
    var r = try a.stemvoorstellen()
    #expect(r.count == 2 && r[i0.personen[0].id]?.naam == "Henk" && r[i0.personen[0].id]?.zeker == true && r[i0.personen[1].id]?.zeker == false)
    try a.nietDeStemVan(i0.personen[1].id, "Henk"); #expect(try a.stemvoorstellen().count == 1)
    // Een naam geven levert meteen een voorstel op in een ander gesprek.
    try a.noem(i1.personen[1].sprekers, "Karin"); r = try a.stemvoorstellen()
    #expect(r[i2.personen[0].id]?.naam == "Karin" && r[i2.personen[0].id]?.zeker == true)
    // Doet Karin daar al mee, dan is het niet meer zeker.
    try a.noem(i2.personen[1].sprekers, "karin"); #expect(try a.stemvoorstellen()[i2.personen[0].id]?.zeker == false); try a.noem(i2.personen[1].sprekers, nil)
    // Een alinea verplaatsen maakt de afdrukken van beide sprekers ongeldig.
    try a.wijsToe([i0.alineas[1].id], aan: i0.personen[0].id); #expect(try a.aantalStemmen() == 3)
    try a.zetStemmen(false); #expect(try a.aantalStemmen() == 0 && a.stemvoorstellen().isEmpty && a.zonderStem().isEmpty && !a.stemmenAan)
    #expect(try a.inhoud(g[1].id).personen[1].naam == "Karin")
}

@Test func prullenbakEnMappen() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), a = try Archief(p, master: n.master), slot = Data(base64Encoded: try KluisMeta.lees(p.meta).postvak)!
    for i in ["aa", "bb", "cc"] { try Postvak.leverIn(voorbeeld(p, id: i), plek: p, openbaar: slot) }
    #expect(a.verwerkPostvak().nieuw == 3)
    let g = try a.gesprekken(); #expect(g.count == 3 && g.allSatisfy { $0.nieuw && $0.map == "Project A" && !$0.zelfGeordend })
    #expect(g.allSatisfy { $0.aandacht.contains { $0.hasPrefix("Misschien dubbel") } }) // Alle drie op hetzelfde moment.
    func binnen() throws -> Set<String> { Set(try JSONDecoder().decode([String].self, from: Data(contentsOf: p.binnen))) }

    try a.naarPrullenbak([g[0].id])
    #expect(try a.gesprekken().count == 2 && a.gesprekken(.prullenbak).map(\.id) == [g[0].id] && a.inPrullenbak() == 1)
    #expect(try Set(a.zoek("gevelrenovatie").map(\.gesprek)).count == 2 && a.mappen()[0].aantal == 2 && a.acties().count == 2 && a.tags()[0].aantal == 2)
    try a.zetTerug([g[0].id]); #expect(try a.gesprekken().count == 3)
    // Zonder prullenbak is definitief wissen onmogelijk.
    try a.wisDefinitief([g[0].id]); #expect(try a.gesprekken().count == 3)
    try a.naarPrullenbak([g[0].id]); try a.wisDefinitief([g[0].id])
    #expect(try a.gesprekken(.prullenbak).isEmpty && a.zoek("gevelrenovatie").count == 2 && FileManager.default.contentsOfDirectory(atPath: p.audio.path).count == 2)
    #expect(try binnen() == ["aa", "bb", "cc"])
    // Komt het toch nog eens binnen, dan blijft het weg en blijft er geen audio liggen.
    let weg = ["aa", "bb", "cc"].first { i in !(try! a.gesprekken().contains { try! a.db.rijen("SELECT bron_id FROM gesprek WHERE id = ?", [.tekst($0.id)])[0].tekst("bron_id") == i }) }!
    try Postvak.leverIn(voorbeeld(p, id: weg), plek: p, openbaar: slot); _ = a.verwerkPostvak()
    #expect(try a.gesprekken().count == 2 && FileManager.default.contentsOfDirectory(atPath: p.postvak.path).isEmpty)

    let over = try a.gesprekken().map(\.id), m = try a.nieuweMap(" Lindelaan "), stand = try a.plaatsen(over)
    #expect(try a.nieuweMap("lindelaan") == m)
    try a.verplaats(over, naar: m); #expect(try a.gesprekken(.map(m)).count == 2 && a.gesprekken()[0].map == "Lindelaan")
    try a.herstel(stand); #expect(try a.gesprekken(.map(m)).isEmpty && a.gesprekken()[0].map == "Project A")
    try a.verplaats(over, naar: m); try a.hernoemMap(m, "Lindelaan 2"); try a.verwijderMap(m)
    #expect(try a.gesprekken().count == 2 && a.aantalZonderMap() == 2 && !a.mappen().contains { $0.id == m })
    try a.nagekeken(over); #expect(try a.gesprekken(.nieuw).isEmpty)
}

@Test func vanzelfOrdenen() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), a = try Archief(p, master: n.master), slot = Data(base64Encoded: try KluisMeta.lees(p.meta).postvak)!
    func lever(_ id: String, _ titel: String, _ map: String?) throws {
        var x = Pakket(bronId: id, titel: titel, start: .now.addingTimeInterval(Double(id.hashValue % 1000) * 3600), duur: 60); x.mappen = map.map { [.init(id: $0, naam: $0)] } ?? []
        try Postvak.leverIn(x, plek: p, openbaar: slot)
    }
    try lever("1", "Weekstart team 12 januari", "Intern"); try lever("2", "Gevel: raming", "Project Lindelaan"); try lever("3", "Gevel: planning", "Project Lindelaan"); try lever("4", "Kazerne", "Gebouw Oost"); try lever("5", "Iets", "Kazerne")
    try lever("6", "Weekstart team 19 januari", nil); try lever("7", "Bewoners Lindelaan", nil); try lever("8", "Gevel: steigers", nil); try lever("9", "Gebouw Oost aanbesteding", nil); try lever("10", "Tandarts", nil); try lever("11", "Overleg 3", nil)
    #expect(a.verwerkPostvak().fouten.isEmpty); #expect(try a.orden() == 4)
    let m = Dictionary(uniqueKeysWithValues: try a.gesprekken().map { ($0.titel, $0.map) })
    #expect(m["Weekstart team 19 januari"] == "Intern" && m["Bewoners Lindelaan"] == "Project Lindelaan" && m["Gevel: steigers"] == "Project Lindelaan" && m["Gebouw Oost aanbesteding"] == "Gebouw Oost")
    #expect(m["Tandarts"] == .some(nil) && m["Overleg 3"] == .some(nil))
    // Wat je zelf weghaalt, zet de app niet terug.
    let g = try a.gesprekken().first { $0.titel == "Bewoners Lindelaan" }!; #expect(g.zelfGeordend)
    try a.verplaats([g.id], naar: nil); #expect(try a.orden() == 0)
}

@Test func vrijdagRonde() {
    var k = Calendar(identifier: .gregorian); k.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
    func d(_ dag: Int, _ uur: Int, _ min: Int = 0) -> Date { k.date(from: .init(year: 2027, month: 1, day: dag, hour: uur, minute: min))! } // 1 en 8 januari zijn vrijdagen.
    var r = Ronde(); #expect(r.aanDeBeurt(d(5, 12), k))
    r.gelukt = d(1, 17, 20)
    #expect(!r.aanDeBeurt(d(1, 18), k) && !r.aanDeBeurt(d(8, 16, 59), k) && r.aanDeBeurt(d(8, 17), k) && r.aanDeBeurt(d(11, 9), k))
    r.gelukt = d(1, 16); #expect(r.aanDeBeurt(d(1, 17), k))
    #expect(Ronde.volgende(d(1, 18), k) == d(8, 17))
}

@Test func anderTranscriptEnTerug() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), a = try Archief(p, master: n.master)
    try Postvak.leverIn(voorbeeld(p), plek: p, openbaar: Data(base64Encoded: KluisMeta.lees(p.meta).postvak)!)
    #expect(a.verwerkPostvak().fouten.isEmpty)
    let id = try a.gesprekken()[0].id, eerst = try a.inhoud(id)
    try a.verbeter(alinea: eerst.alineas[1].id, "Helemaal akkoord.")
    try a.noem([eerst.alineas[0].spreker!], "Karin")
    #expect(try a.uitschriften(id).map(\.model) == ["krisp"])
    // Het model telt zelf: spreker 1 is hier Samir, spreker 2 is Karin, en er is een derde stem.
    try a.bewaar(id, model: "lokaal", rekentijd: 2, [.init(start: 3.2, eind: 8, spreker: 2, tekst: "De gevelrenovatie begint direct.", tijden: [3.2, 3.5, 5, 6]), .init(start: 9.1, eind: 10, spreker: 1, tekst: "Akkoord.", tijden: [9.1]), .init(start: 9.9, eind: 10, spreker: 3, tekst: "Hallo.", tijden: [9.9])])
    #expect(try a.inhoud(id).alineas.map(\.tekst) == ["De gevelrenovatie begint in één keer.", "Helemaal akkoord."])
    let v = try a.uitschriften(id)
    #expect(v.map(\.actief) == [true, false] && v[0].stukken[1].tekst == "Akkoord." && v[0].stukken[0].tijden.count == 6)
    try a.gebruik(id, model: "lokaal")
    let i = try a.inhoud(id), wie = Dictionary(uniqueKeysWithValues: i.personen.flatMap { q in q.sprekers.map { ($0, q.naam) } })
    #expect(i.alineas.map { wie[$0.spreker!]! } == ["Karin", "Samir", "Spreker 2"])
    #expect(try a.zoek("direct").count == 1); #expect(try a.zoek("keer").isEmpty)
    #expect(try a.uitschriften(id).map(\.actief) == [false, true])
    try a.gebruik(id, model: "krisp")
    let t = try a.inhoud(id)
    #expect(t.alineas.map(\.tekst) == ["De gevelrenovatie begint in één keer.", "Helemaal akkoord."] && t.alineas[1].bewerkt && t.personen.map(\.naam) == ["Karin", "Samir"])
    #expect(try a.zoek("keer").count == 1); #expect(try a.zoek("direct").isEmpty)
    #expect(throws: Fout.self) { try a.gebruik(id, model: "bestaat niet") }
    try a.naarPrullenbak([id]); try a.wisDefinitief([id]); #expect(try a.uitschriften(id).isEmpty)
}

@Test func uitschrijvenZonderKrisptekst() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), a = try Archief(p, master: n.master)
    var k = try voorbeeld(p); k.alineas = []; k.meldingen = ["Krisp heeft geen transcript van dit gesprek."]
    try Postvak.leverIn(k, plek: p, openbaar: Data(base64Encoded: KluisMeta.lees(p.meta).postvak)!)
    #expect(a.verwerkPostvak().fouten.isEmpty)
    let id = try a.gesprekken()[0].id
    #expect(try a.uitschriften(id).isEmpty)
    try a.bewaar(id, model: "lokaal", rekentijd: 1, [.init(start: 1, eind: 3, spreker: 1, tekst: "Goedemorgen.", tijden: [1]), .init(start: 4, eind: 5, spreker: 0, tekst: "Ja.", tijden: [4])])
    try a.gebruik(id, model: "lokaal")
    #expect(try a.gesprekken()[0].heeftTranscript && a.gesprekken()[0].meldingen.isEmpty); #expect(try a.inhoud(id).personen.map(\.naam) == ["Spreker 1"])
    #expect(try a.uitschriften(id).map(\.model) == ["lokaal"])
}
