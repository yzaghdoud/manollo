import CryptoKit
import Foundation
import Testing
@testable import GesprekkenKit

private let wb: Set<String> = Set("we wij ik je hij de het een en of in op aan bij met van voor om te is zijn was wil graag dat die nieuwe huizen huis bouwen daar kosten ome oud zacht omen omen doorgenomen gevraagd team werkt planning bellen morgen kun jij over offerte heb hebben stukken staan klaar er donderdag niet gemeente heeft als project kuipers case zien mevrouw baklog backlog update sturen deadline zetten haven oplevering week kamer dezelfde plan plannen groot grote".split(separator: " ").map(String.init))
private func gewoon(_ w: String) -> Bool { wb.contains(w) }
private func lijst(_ w: String...) -> Woordenlijst { .init(w.map { .init(woord: $0) }) }

@Test func opschonenHaaltAlleenHaperingenWeg() {
    for (van, naar) in [
        ("Eh ik wil ik wil graag dat de de planning eh volgende week klaar is.", "Ik wil graag dat de planning volgende week klaar is."),
        ("Ik wil, ik wil morgen bellen.", "Ik wil morgen bellen."), ("Dat is, uhm, goed.", "Dat is, goed."), ("We gaan door eh. Daarna stoppen we.", "We gaan door. Daarna stoppen we."),
        ("De pro- project is klaar.", "De project is klaar."), ("Uh. Ja, dat klopt.", "Ja, dat klopt."), ("Kun je kun je kun je dit doen?", "Kun je dit doen?"),
    ] { #expect(Dicteertekst.schoon(van) == naar) }
    // Dit blijft letterlijk staan.
    for t in ["Ik zei dat dat huis van hem is.", "Dat is heel heel mooi.", "Het nummer is 06 12 12 34 34.", "De code is vijf vijf drie.", "Bel Jan Jan de Vries.", "Karin Karin, kom eens.", "Ja, ja, dat weet ik.", "Stop. Stop daarmee.", "In- en uitgang, voor- en nadelen.",
              "Op 14 maart 2027 kost het 1.250.000 euro.", "EH is een afkorting.", "Regel een.\nRegel twee.", "Had had moeten zijn.", "Twee twee-persoonskamers.", "Could you please send me the final report before Friday?", "Om 10:10 10 mensen."] { #expect(Dicteertekst.schoon(t) == t) }
    #expect(Dicteertekst.schoon("") == ""); #expect(Dicteertekst.schoon("Eh. Uhm.") == "")
}
@Test func woordenlijstZetNamenRecht() {
    let l = Woordenlijst([.init(woord: "Nieuwenhuizen"), .init(woord: "Victor Quintus"), .init(woord: "Lindenhuis"), .init(woord: "Marije Rijsterveld"), .init(woord: "SPvE"), .init(woord: "DVO"), .init(woord: "Kuijpers"), .init(woord: "Zuidvliet"), .init(woord: "Oomen"), .init(woord: "Zandvoord", anders: ["Zandvad", "zand oord"]), .init(woord: "backlog", anders: ["baklog"])])
    for (van, naar) in [
        ("Jorrit Postma en Marije Reisterveld zijn er niet.", "Jorrit Postma en Marije Rijsterveld zijn er niet."), ("Mevrouw Kuipers, wil de case zien.", "Mevrouw Kuijpers, wil de case zien."),
        ("Ik bel met Nieuwen Huizen over de offerte.", "Ik bel met Nieuwenhuizen over de offerte."), ("De stukken van Lindenhuus staan klaar.", "De stukken van Lindenhuis staan klaar."), ("Het spve is klaar.", "Het SPvE is klaar."), ("De D V O is klaar.", "De DVO is klaar."),
        ("Met Zandvad en Omen doorgenomen.", "Met Zandvoord en Oomen doorgenomen."), ("Zet het in de baklog.", "Zet het in de backlog."), ("Ik sprak (victor quintus).", "Ik sprak (Victor Quintus)."), ("met zand oord gebeld", "met Zandvoord gebeld"),
    ] { #expect(l.verbeter(van, gewoon: gewoon) == naar) }
    // Gewone woorden, getallen en afleidingen blijven staan.
    for t in ["We bouwen daar nieuwe huizen.", "Nieuwe huizen zijn duur.", "De Zuidvlietse buurt.", "Om 14.00 uur op 3 maart 2027.", "Kuijpers belt.", "De NEN 2580.", "de omen zijn goed", "Dubbele  spatie  blijft."] { #expect(l.verbeter(t, gewoon: gewoon) == t) }
    #expect(lijst("Kuijpers", "Kuipers").verbeter("De heer Kuipers belt.", gewoon: gewoon) == "De heer Kuipers belt.")
    #expect(lijst("Hoogeveen").verbeter("De Hoogeveense raad en Hoogeveens beleid.", gewoon: gewoon) == "De Hoogeveense raad en Hoogeveens beleid.")
    let b = Woordenlijst([.init(woord: "Met vriendelijke groet,\nSZ", anders: ["mijn groet"], blok: true)])
    #expect(b.verbeter("Tot morgen. Mijn groet.", blokken: true, gewoon: gewoon).contains("Met vriendelijke groet,\nSZ")); #expect(b.verbeter("Tot morgen. Mijn groet.", gewoon: gewoon) == "Tot morgen. Mijn groet.")
}
@Test func lerenVanEenVerbetering() {
    func v(_ a: String, _ b: String) -> [String] { Woordenlijst.voorstellen(oud: a, nieuw: b).map { "\($0.hoorde)>\($0.woord)" } }
    #expect(v("Ik sprak met Zandvad en omen.", "Ik sprak met Zandvoord en Oomen.") == ["Zandvad>Zandvoord", "omen>Oomen"]); #expect(v("Bel nieuwe huizen morgen.", "Bel Nieuwenhuizen morgen.") == ["nieuwe huizen>Nieuwenhuizen"])
    #expect(v("dat is goed.", "Dat is goed!").isEmpty); #expect(v("Om 10 uur.", "Om 11 uur.").isEmpty); #expect(v("Het is klaar.", "Het is morgen klaar.").isEmpty)
    #expect(v("een twee drie vier vijf zes", "heel andere zin met veel meer woorden erin").isEmpty); #expect(v("zelfde", "zelfde").isEmpty)
}

private func nieuw() throws -> (Plek, Archief, Data, Data) {
    let p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)")); try p.maakMappen()
    let m = try Kluis.maak(p, wachtwoord: "een lang testwachtwoord").master; return (p, try Archief(p, master: m), m, try KluisMeta.openbaar(p))
}
@Test func dictatenStaanApartInDeKluis() throws {
    let (p, a, _, pub) = try nieuw(); let d = Dictaat(duur: 4, tekst: "Een geheim dictaat over de zeppelin.", gehoord: "eh een geheim", app: "Mail")
    // Inleveren kan zonder sleutel, dus ook als de kluis op slot is. In het bestand staat niets leesbaars.
    try Dictaatbus.leverIn(d, plek: p, openbaar: pub); let u = try #require(Dictaatbus.wachtend(p).first); let ruw = try Data(contentsOf: u); for w in ["zeppelin", "Mail", "geheim"] { #expect(ruw.range(of: Data(w.utf8)) == nil) }
    #expect(Postvak.wachtend(p).isEmpty); #expect(throws: (any Error).self) { try Dictaatbus.open(u, prive: .init()) }
    #expect(a.verwerkDictaten(dagen: 30) == 1); #expect(Dictaatbus.wachtend(p).isEmpty); let g = try a.dictaten(); #expect(g.count == 1 && g[0].tekst == d.tekst && g[0].app == "Mail")
    // Los van de overleggen: niet in de lijst en niet in zoeken.
    #expect(try a.gesprekken().isEmpty && a.zoek("zeppelin").isEmpty)
    try a.verbeter(dictaat: d.id, "Anders."); #expect(try a.dictaten()[0].tekst == "Anders."); try a.wis(dictaten: [d.id]); #expect(try a.dictaten().isEmpty)
}
@Test func dictatenVerdwijnenNaDeTermijn() throws {
    let (p, a, _, pub) = try nieuw(), nu = Date()
    try a.voegToe([.init(id: "oud", op: nu.addingTimeInterval(-31 * 86400), duur: 1, tekst: "oud"), .init(id: "jong", op: nu.addingTimeInterval(-29 * 86400), duur: 1, tekst: "jong"), .init(id: "flow", op: nu.addingTimeInterval(-400 * 86400), duur: 1, tekst: "flow", bron: "wispr")])
    a.verwerkDictaten(dagen: Bewaartermijn.altijd, nu: nu); #expect(try a.dictaten().count == 3); a.verwerkDictaten(dagen: 30, nu: nu); #expect(try a.dictaten().map(\.id) == ["jong", "flow"])
    // Ook wat nog klaarligt bij een gesloten kluis verdwijnt op tijd.
    try Dictaatbus.leverIn(.init(id: "wacht", duur: 1, tekst: "x"), plek: p, openbaar: pub); Dictaatbus.ruimOp(p, dagen: 30, nu: nu); #expect(Dictaatbus.wachtend(p).count == 1); Dictaatbus.ruimOp(p, dagen: 30, nu: nu.addingTimeInterval(31 * 86400)); #expect(Dictaatbus.wachtend(p).isEmpty)
    // Wat je uit Wispr Flow verwijdert, komt bij opnieuw overnemen niet terug.
    try a.wis(dictaten: ["flow"]); #expect(try a.voegToe([.init(id: "flow", duur: 1, tekst: "flow", bron: "wispr")]) == 0)
}
@Test func woordenlijstInDeKluisEnErbuiten() throws {
    let (p, a, m, _) = try nieuw(); let i = try a.zet(.init(woord: "Zandvoord", anders: ["Zandvad"])); #expect(try a.zet(.init(woord: "zandvoord", anders: ["zand oord", "Zandvad"])) == i)
    #expect(try a.woorden().map(\.anders) == [["Zandvad", "zand oord"]]); try a.zet(.init(id: i, woord: "Zandvoord", anders: [])); #expect(try a.woorden() == [.init(id: i, woord: "Zandvoord")]); #expect(throws: Fout.self) { try a.zet(.init(woord: " ")) }; #expect(throws: Fout.self) { try a.zet(.init(woord: "blok", blok: true)) }
    if SecureEnclave.isAvailable {
        try Woordkopie.schrijf(a.woorden(), p); #expect(Woordkopie.lees(p) == (try a.woorden())); let b = try Data(contentsOf: p.map.appendingPathComponent("woorden.slot")); #expect(b.range(of: Data("Zandvoord".utf8)) == nil && b.range(of: m) == nil)
        try Woordkopie.schrijf([], p); #expect(Woordkopie.lees(p).isEmpty)
    }
}
@Test func woordenlijstGeldtVoorTranscripten() throws {
    let (p, a, _, pub) = try nieuw(); a.gewoon = gewoon; try a.zet(.init(woord: "Rijsterveld"))
    var k = Pakket(bronId: "g", titel: "T", start: .now, duur: 60); k.alineas = [.init(start: 0, spreker: "Karin", tekst: "Mevrouw Reisterveld belt.")]; try Postvak.leverIn(k, plek: p, openbaar: pub); #expect(a.verwerkPostvak().fouten.isEmpty)
    let id = try #require(a.gesprekken().first).id; #expect(try a.inhoud(id).alineas[0].tekst == "Mevrouw Rijsterveld belt."); #expect(try !a.zoek("Rijsterveld").isEmpty)
    // Wat de bron gaf, blijft bewaard.
    #expect(try a.uitschriften(id)[0].stukken[0].tekst == "Mevrouw Reisterveld belt.")
    try a.bewaar(id, model: "cohere", rekentijd: 1, [.init(start: 0, eind: 3, spreker: 1, tekst: "Ik zie Reisterveld morgen.", tijden: [0, 1, 1.5, 2])]); try a.gebruik(id, model: "cohere")
    #expect(try a.inhoud(id).alineas[0].tekst == "Ik zie Rijsterveld morgen."); #expect(try a.uitschriften(id).first { $0.actief }?.stukken[0].tekst == "Ik zie Reisterveld morgen.")
}
@Test func claudeLeestDictatenAlleenApart() throws {
    let (_, a, _, _) = try nieuw(); try a.voegToe([.init(duur: 1, tekst: "Over de zeppelin.")]); func vraag(_ g: String) -> String { var v = Archief.Claudevraag(); if g != "dictaten" { v.vraag = "zeppelin" }; do { return try a.voorClaude(g, v) } catch { return error.localizedDescription } }
    #expect(!a.claude.dictaten); #expect(vraag("dictaten").contains("niet meelezen")); var c = a.claude; c.stand = .ordenen; try a.zetClaude(c); #expect(vraag("dictaten").contains("apart aanzetten")); #expect(!vraag("zoek").contains("Over de"))
    c.dictaten = true; try a.zetClaude(c); #expect(vraag("dictaten").contains("Over de zeppelin.")); #expect(!vraag("zoek").contains("Over de")); c.stand = .uit; try a.zetClaude(c); #expect(vraag("dictaten").contains("niet meelezen"))
}
@Test func oudeDagenUitWisprVerhuizen() throws {
    let (p, a, m, pub) = try nieuw(); let dag = Date(timeIntervalSince1970: 1_790_000_000)
    for (id, n) in [("wispr-dictaat-2026-09-21", ""), ("wispr-dictaat-2026-09-22", "Zelf iets bijgeschreven"), ("echt", "")] { var k = Pakket(bronId: id, titel: id, start: dag, duur: 90); k.bron = "wispr"; k.eigenNotities = n; k.tags = ["Dictaat"]; k.alineas = [.init(start: 0, spreker: "", tekst: "Eerste \(id)"), .init(start: 60, spreker: "", tekst: "Tweede \(id)")]; try Postvak.leverIn(k, plek: p, openbaar: pub) }
    #expect(a.verwerkPostvak().fouten.isEmpty); try a.db.uitvoeren("PRAGMA user_version = 7"); let b = try Archief(p, master: m)
    // Wie er zelf iets bij schreef, houdt het gesprek.
    #expect(Set(try b.gesprekken().map(\.titel)) == ["echt", "wispr-dictaat-2026-09-22"]); #expect(try b.dictaten().map(\.tekst) == ["Tweede wispr-dictaat-2026-09-21", "Eerste wispr-dictaat-2026-09-21"]); #expect(try b.zoek("Tweede").count == 2)
    #expect(try b.db.rijen("PRAGMA foreign_key_check").isEmpty && b.db.rijen("SELECT 1 FROM gesprek_tag t WHERE NOT EXISTS (SELECT 1 FROM gesprek g WHERE g.id = t.gesprek)").isEmpty)
}

@Test func zelfdeVormStaatMaarEenKeerInDeLijst() throws {
    let (_, a, _, _) = try nieuw()
    try a.zet(.init(woord: "Zandvoord", anders: ["Zandvad"])); try a.zet(.init(woord: "Zandvoord", anders: ["zandvad", "zand oord"]))
    #expect(try a.woorden().map(\.anders) == [["Zandvad", "zand oord"]])
}
