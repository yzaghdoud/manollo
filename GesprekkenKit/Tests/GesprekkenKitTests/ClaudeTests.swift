import Testing
import Foundation
@testable import GesprekkenKit

private func kluis() throws -> (Archief, [String: String]) {
    let p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)")); try p.maakMappen()
    let n = try Kluis.maak(p, wachtwoord: "een lang testwachtwoord"), pub = try KluisMeta.openbaar(p)
    func lever(_ id: String, _ titel: String, dagen: Double, map: String?, _ a: [(String, String)], punten: [String] = [], acties: [Pakket.Actie] = []) throws {
        var k = Pakket(bronId: id, titel: titel, start: .now.addingTimeInterval(-dagen * 86400), duur: Double(a.count) * 10)
        k.alineas = a.enumerated().map { .init(start: Double($0) * 10, spreker: $1.0, tekst: $1.1) }; k.kernpunten = punten; k.acties = acties
        if let map { k.mappen = [.init(id: map, naam: map)] }
        try Postvak.leverIn(k, plek: p, openbaar: pub)
    }
    try lever("a", "Sloop school", dagen: 1, map: "Bouw", [("Karin Smit", "De sloopkosten vallen hoger uit door asbest."), ("Erik Bos", "Dan moet het budget omhoog."), ("Erik Bos", "Ik bel de aannemer.")], punten: ["Asbest maakt de sloop duurder"], acties: [.init(id: nil, titel: "Aannemer bellen", eigenaar: "Erik Bos", klaar: false), .init(id: nil, titel: "Oude actie", eigenaar: "Karin Smit", klaar: true)])
    try lever("b", "Geheim overleg", dagen: 2, map: "Provincie · Programma", [("Karin Smit", "Het asbest in de kelder is vertrouwelijk.")], acties: [.init(id: nil, titel: "Kluis regelen", eigenaar: "Erik Bos", klaar: false)])
    try lever("c", "Lang", dagen: 40, map: nil, (0..<600).map { ($0 % 2 == 0 ? "Karin Smit" : "Speaker 2", "Dit is zin nummer \($0) over de planning van de verbouwing en alles wat daarbij hoort.") })
    let a = try Archief(p, master: n.master); #expect(a.verwerkPostvak().fouten.isEmpty)
    return (a, Dictionary(uniqueKeysWithValues: try a.gesprekken().map { ($0.titel, Archief.kort($0.id)) }))
}
private func vraag(_ f: (inout Archief.Claudevraag) -> Void) -> Archief.Claudevraag { var v = Archief.Claudevraag(); f(&v); return v }

@Test func claudeLeestAlleenWatMag() throws {
    let (a, id) = try kluis()
    // Uit zolang je het niet aanzet.
    #expect(throws: (any Error).self) { try a.voorClaude("zoek", .init()) }
    var t = Claudetoegang(); t.aan = true; try a.zetClaude(t); #expect(a.claude == t)
    #expect(try a.voorClaude("zoek", vraag { $0.vraag = "asbest" }).contains("Geheim overleg"))
    // Een dichte map bestaat voor Claude niet: niet in zoeken, lijsten, acties, tellingen, foutmeldingen of op id.
    t.dicht = [try a.mappen().first { $0.naam.hasPrefix("Provincie") }!.id]; try a.zetClaude(t)
    var alles = [try a.voorClaude("zoek", vraag { $0.vraag = "asbest kelder vertrouwelijk" }), try a.voorClaude("zoek", .init()), try a.voorClaude("acties", .init())]
    for v in [vraag { $0.id = id["Geheim overleg"] }, vraag { $0.id = id["Geheim overleg"]; $0.woorden = "asbest" }] { do { _ = try a.voorClaude("lees", v); Issue.record("had niet gemogen") } catch { alles.append(error.localizedDescription) } }
    do { _ = try a.voorClaude("zoek", vraag { $0.map = "provincie" }); Issue.record("had niet gemogen") } catch { alles.append(error.localizedDescription) }
    for x in alles { #expect(!x.contains("Geheim") && !x.contains("Provincie") && !x.contains("Kluis regelen") && !x.contains("kelder"), "\(x)") }
    #expect(alles[0].contains("Sloop school"))
    t.zonderMapDicht = true; try a.zetClaude(t); #expect(try !a.voorClaude("zoek", .init()).contains("Lang"))
    // In de prullenbak is weg.
    try a.naarPrullenbak(try a.gesprekken().filter { $0.titel == "Sloop school" }.map(\.id)); #expect(try a.voorClaude("zoek", vraag { $0.vraag = "asbest" }).hasPrefix("Niets"))
    #expect(a.claudeLezingen.count > 3)
}
@Test func claudeKrijgtKorteAntwoorden() throws {
    let (a, id) = try kluis(); var t = Claudetoegang(); t.aan = true; try a.zetClaude(t)
    let z = try a.voorClaude("zoek", vraag { $0.vraag = "wat is er gezegd over het budget voor asbest" })
    #expect(z.components(separatedBy: "\n")[0].contains("Sloop school"), "\(z)"); #expect(z.contains("0:00 Karin: ")); #expect(z.count < 700)
    let k = try a.voorClaude("lees", vraag { $0.id = id["Sloop school"] })
    #expect(k.contains("Asbest maakt") && k.contains("Erik Bos: Aannemer bellen") && !k.contains("Oude actie") && k.count < 400, "\(k)")
    // Lang transcript in stukken, zonder iets over te slaan of dubbel te geven.
    var van = "0:00", gezien = "", n = 0
    while n < 40 { let d = try a.voorClaude("lees", vraag { $0.id = id["Lang"]; $0.deel = "transcript"; $0.van = van }); #expect(d.count < 7000); gezien += d; n += 1
        guard let r = d.range(of: "van=") else { break }; van = String(d[r.upperBound...].prefix { $0 != "," }) }
    for x in 0..<600 { #expect(gezien.components(separatedBy: "nummer \(x) over").count == 2, "zin \(x)") }
    let w = try a.voorClaude("lees", vraag { $0.id = id["Lang"]; $0.woorden = "333" }); #expect(w.contains("nummer 333") && w.contains("nummer 332") && !w.contains("nummer 330") && w.count < 500, "\(w)")
    #expect(try a.voorClaude("acties", vraag { $0.persoon = "erik" }).contains("Kluis regelen")); #expect(try !a.voorClaude("acties", vraag { $0.persoon = "erik" }).contains("Oude"))
    #expect(try a.voorClaude("zoek", vraag { $0.map = "bouw" }).contains("Sloop")); #expect(try !a.voorClaude("zoek", vraag { $0.van = "2020-01-01"; $0.tot = "2020-02-01" }).contains("Sloop"))
    #expect(throws: (any Error).self) { try a.voorClaude("zoek", vraag { $0.van = "vorige week" }) }
    #expect(throws: (any Error).self) { try a.voorClaude("wis", .init()) }
}
@Test func titelsHerkennen() throws {
    for t in ["Gesprek in Microsoft Teams", "Gesprek aan tafel", "Opname", "Zoom meeting", "Gesprek in Google Chrome", "Meeting 12-3", "Gesprek in een andere app"] { #expect(Titelhulp.algemeen(t), "\(t)") }
    for t in ["The Park", "TS NRD", "Bestuursvergadering Silverpeople", "Overleg Hoogeveen", "Henk >"] { #expect(!Titelhulp.algemeen(t), "\(t)") }
    #expect(Titelhulp.netjes("Titel: \"sloopkosten school.\"\n") == "Sloopkosten school"); #expect(Titelhulp.netjes("Gesprek") == nil); #expect(Titelhulp.netjes("") == nil)
    let stof = ["Karin: De verbouwing van de Lindelaan kost 40 mille."]
    #expect(Titelhulp.verzonnen("Verbouwing in Amsterdam", stof) == ["Amsterdam"]); #expect(Titelhulp.verzonnen("Kosten verbouwing Lindelaan", stof).isEmpty); #expect(Titelhulp.verzonnen("Verbouwing kost 50 mille", stof) == ["50"])
    let (a, _) = try kluis(), g = try a.gesprekken()
    #expect(try a.titelstof(g.first { $0.titel == "Lang" }!.id).count == 5); #expect(try a.titelstof(g.first { $0.titel == "Sloop school" }!.id)[0].contains("asbest"))
    #expect(Overlegwacht.vergadert("com.microsoft.teams2") && Overlegwacht.vergadert("com.google.Chrome") && !Overlegwacht.vergadert("com.spotify.client"))
}

@Test func samenvattingEnMapvoorstel() throws {
    let (a, id) = try kluis(); var t = Claudetoegang(); t.aan = true; try a.zetClaude(t)
    let g = try a.gesprekken(), lang = g.first { $0.titel == "Lang" }!.id, geheim = g.first { $0.titel == "Geheim overleg" }!.id
    #expect(try a.nogSamenTeVatten() == [geheim, lang])
    // Alles zit erin, niets dubbel.
    let s = try a.samenvatstof(lang); #expect(s.allSatisfy { $0.count <= 3400 }); for x in 0..<600 { #expect(s.joined(separator: "\n").components(separatedBy: "nummer \(x) over").count == 2) }
    try a.zetSamenvatting(lang, .init(kort: "Spreker 2 en Karin Smit bespreken de planning.", punten: ["Spreker 2 regelt de steiger"]))
    #expect(try a.inhoud(lang).samenvatting?.kort == "Spreker 2 en Karin Smit bespreken de planning.")
    // Een naam geven werkt door in de samenvatting, in zoeken en bij Claude.
    try a.noem(a.inhoud(lang).personen.first { !$0.bekend }!.sprekers, "Mario Bos")
    #expect(try a.inhoud(lang).samenvatting?.punten == ["Mario Bos regelt de steiger"])
    #expect(try a.voorClaude("lees", vraag { $0.id = id["Lang"] }).contains("Mario Bos regelt de steiger")); #expect(try a.voorClaude("zoek", vraag { $0.vraag = "steiger" }).contains("Lang"))
    #expect(try a.nogSamenTeVatten() == [geheim])
    // Het derde gesprek gaat over sloop en asbest: dat lijkt op Bouw.
    try a.hernoem(lang, "Asbest in de sloopschool"); #expect(try a.mapvoorstellen(lang).first?.naam == "Bouw")
    try a.zetControle([lang], true); #expect(try a.gesprekken(.controle).map(\.id) == [lang]); try a.zetControle([lang], false); #expect(try a.gesprekken(.controle).isEmpty); #expect(try a.gesprekken().filter { $0.id == lang && $0.nieuw }.isEmpty)
}
