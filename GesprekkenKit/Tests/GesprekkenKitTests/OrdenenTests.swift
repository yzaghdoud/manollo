import Testing
import Foundation
import LocalAuthentication
@testable import GesprekkenKit

private struct Opzet { let p: Plek, a: Archief, master: Data, pub: Data
    init(_ n: Int = 12) throws {
        p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)")); try p.maakMappen()
        master = try Kluis.maak(p, wachtwoord: "een lang testwachtwoord").master; pub = try KluisMeta.openbaar(p); a = try Archief(p, master: master)
        for i in 0..<n { try lever("los\(i)", "Los gesprek \(i)", dagen: Double(i) + 1, map: nil, "Gewone tekst nummer \(i).") }
        try lever("bouw", "Sloop school", dagen: 50, map: "Bouw", "De aannemer belt."); try lever("geheim", "Geheim overleg", dagen: 51, map: "Provincie · Programma", "Het woord zeppelin valt alleen hier.")
        #expect(a.verwerkPostvak().fouten.isEmpty)
    }
    func lever(_ id: String, _ titel: String, dagen: Double, map: String?, _ t: String) throws {
        var k = Pakket(bronId: id, titel: titel, start: .now.addingTimeInterval(-dagen * 86400), duur: 60); k.alineas = [.init(start: 0, spreker: "Karin Smit", tekst: t)]; if let map { k.mappen = [.init(id: map, naam: map)] }
        try Postvak.leverIn(k, plek: p, openbaar: pub)
    }
    func stand(_ s: Claudetoegang.Stand, dicht: [String] = []) throws { var c = a.claude; c.stand = s; c.dicht = Set(try a.mappen().filter { dicht.contains($0.naam) }.map(\.id)); try a.zetClaude(c) }
    func vraag(_ g: String, _ f: (inout Archief.Claudevraag) -> Void = { _ in }) throws -> String { var v = Archief.Claudevraag(); f(&v); return try a.voorClaude(g, v) }
    func fout(_ g: String, _ f: (inout Archief.Claudevraag) -> Void = { _ in }) -> String { do { return "GEEN FOUT: " + (try vraag(g, f)) } catch { return error.localizedDescription } }
    func id(_ t: String) throws -> String { Archief.kort(try #require(a.gesprekken().first { $0.titel == t }).id) }
    func map(_ t: String) throws -> String? { try a.gesprekken().first { $0.titel == t }?.map }
    var plaatsen: [String] { get throws { try a.gesprekken().map { "\($0.titel)|\($0.map ?? "-")" }.sorted() } }
}

@Test func standenBepalenWatClaudeMag() throws {
    let o = try Opzet(3), voor = try o.plaatsen, los = try o.id("Los gesprek 1")
    let pogingen: [(String, (inout Archief.Claudevraag) -> Void)] = [("map_maken", { $0.naam = "X" }), ("map_hernoemen", { $0.map = "Bouw"; $0.naam = "X" }), ("indelen", { $0.indeling = [.init(map: "Bouw", gesprekken: [los])] })]
    #expect(o.a.claude.stand == .uit); for (g, f) in pogingen { #expect(o.fout(g, f).contains("niet meelezen")) }; #expect(o.fout("mappen").contains("niet meelezen"))
    try o.stand(.lezen); #expect(try o.vraag("mappen").contains("Bouw: 1")); for (g, f) in pogingen { #expect(o.fout(g, f).contains("alleen lezen")) }
    #expect(try o.plaatsen == voor && o.a.mappen().count == 2 && o.a.claudeReeksen().isEmpty)
    // Wissen, exporteren en instellingen bestaan niet, in geen enkele stand.
    try o.stand(.ordenen); for g in ["verwijder", "wis", "map_verwijderen", "exporteer", "audio", "wachtwoord", "zetClaude", "draaiTerug"] { #expect(o.fout(g).hasPrefix("Onbekend")) }
    // Een oude instelling zonder de nieuwe stand is alleen lezen, en houdt zijn afgeschermde mappen.
    let oud = try JSONDecoder().decode(Claudetoegang.self, from: Data(#"{"aan":true,"dicht":[2],"zonderMapDicht":true}"#.utf8)); #expect(oud.stand == .lezen && oud.dicht == [2] && oud.zonderMapDicht)
}

@Test func claudeBladertDoorAllesOokTijdensIndelen() throws {
    let o = try Opzet(57); try o.stand(.ordenen); _ = try o.vraag("map_maken") { $0.naam = "Archief" }
    #expect(try o.vraag("mappen").contains("Archief: 0")); #expect(try o.vraag("mappen").contains("Zonder map: 57"))
    var gezien: [String] = [], na: String?, rondes = 0
    while rondes < 20 {
        rondes += 1; let t = try o.vraag("zoek") { $0.zonder_map = true; $0.max = 10; $0.na = na }
        let ids = t.split(separator: "\n").filter { $0.contains("Los gesprek") }.map { String($0.prefix(6)) }; gezien += ids
        // Meteen indelen: de rest van de lijst mag daardoor niet verspringen.
        if !ids.isEmpty { #expect(try o.vraag("indelen") { $0.indeling = [.init(map: "Archief", gesprekken: ids)]; $0.opdracht = "Alles naar archief" }.hasSuffix("\(ids.count) gelukt, 0 mislukt.")) }
        guard let r = t.firstRange(of: "na=") else { break }; na = String(t[r.upperBound...].prefix(6))
    }
    #expect(gezien.count == 57 && Set(gezien).count == 57); #expect(try o.vraag("mappen").contains("Archief: 57")); #expect(try o.a.claudeReeksen().count == 2)
    // Op periode.
    let d = DateFormatter(); d.locale = .init(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd"
    let p = try o.vraag("zoek") { $0.map = "Archief"; $0.van = d.string(from: .now.addingTimeInterval(-5 * 86400)); $0.max = 50 }; #expect(p.split(separator: "\n").count == 5)
    // Ook zoeken op woorden kan verder, zonder dubbele.
    let een = try o.vraag("zoek") { $0.vraag = "gewone"; $0.max = 25 }, k = try #require(een.firstRange(of: "na=")), twee = try o.vraag("zoek") { $0.vraag = "gewone"; $0.max = 25; $0.na = String(een[k.upperBound...].prefix(6)) }
    func ids(_ t: String) -> Set<String> { Set(t.split(separator: "\n").filter { !$0.hasPrefix(" ") && !$0.hasPrefix("(") }.map { String($0.prefix(6)) }) }
    #expect(ids(een).count == 25 && ids(twee).count == 25 && ids(een).isDisjoint(with: ids(twee)))
}

@Test func claudeDeeltInEnMeldtPerGesprek() throws {
    let o = try Opzet(4); try o.stand(.ordenen)
    #expect(try o.vraag("map_maken") { $0.naam = "  bouw " } == "De map Bouw bestond al."); #expect(try o.a.mappen().count == 2)
    #expect(try o.vraag("map_hernoemen") { $0.map = "Bouw"; $0.naam = "provincie · programma" }.contains("bestaat al")); #expect(try o.a.mappen().map(\.naam).contains("Bouw"))
    #expect(try o.vraag("map_hernoemen") { $0.map = "bouw"; $0.naam = "Bouwzaken" }.contains("heet nu Bouwzaken"))
    let a = try o.id("Los gesprek 0"), b = try o.id("Los gesprek 1"), s = try o.id("Sloop school")
    let t = try o.vraag("indelen") { $0.indeling = [.init(map: "Bouwzaken", gesprekken: [a, "ffffff", a, s]), .init(map: "Bestaat niet", gesprekken: [b])] }
    #expect(t.contains("\(a) ok") && t.contains("ffffff MISLUKT: niet gevonden") && t.contains("\(a) MISLUKT: staat twee keer") && t.contains("\(b) MISLUKT: deze map bestaat niet")); #expect(t.hasSuffix("2 gelukt, 3 mislukt."))
    #expect(try o.map("Los gesprek 0") == "Bouwzaken"); #expect(try o.map("Los gesprek 1") == nil)
    _ = try o.vraag("indelen") { $0.indeling = [.init(map: "", gesprekken: [a])] }; #expect(try o.map("Los gesprek 0") == nil)
    #expect(o.fout("indelen") { $0.indeling = [.init(map: "Bouwzaken", gesprekken: (0..<201).map(String.init))] }.contains("Hooguit 200")); #expect(o.fout("map_maken") { $0.naam = "  " }.contains("naam"))
}

@Test func afgeschermdBlijftOnzichtbaarOokBijOrdenen() throws {
    let o = try Opzet(3); let g = try o.id("Geheim overleg"); try o.stand(.ordenen, dicht: ["Provincie · Programma"])
    let los = try o.id("Los gesprek 0")
    #expect(try o.vraag("zoek") { $0.vraag = "zeppelin" }.hasPrefix("Niets gevonden"))
    var alles = [try o.vraag("mappen"), try o.vraag("zoek"), try o.vraag("acties"), try o.vraag("zoek") { $0.vraag = "karin" }]
    alles += [try o.vraag("indelen") { $0.indeling = [.init(map: "Bouw", gesprekken: [g])] }, o.fout("lees") { $0.id = g }, o.fout("zoek") { $0.na = g }, o.fout("map_hernoemen") { $0.map = "Programma"; $0.naam = "X" }]
    for x in alles { #expect(!x.contains("Geheim") && !x.contains("Provincie") && !x.contains("Programma") || x.hasPrefix("Er is geen map met de naam Programma"), "\(x)") }
    #expect(try o.map("Geheim overleg") == "Provincie · Programma")
    // Niet hernoemen, niet namaken, er niets in zetten en ook geen nieuwe map in een afgeschermde groep.
    for (w, f) in [("map_hernoemen", { $0.map = "Provincie · Programma"; $0.naam = "X" }), ("map_maken", { $0.naam = "provincie · programma" }), ("map_maken", { $0.naam = "Provincie · Nieuw" }), ("map_hernoemen", { $0.map = "Bouw"; $0.naam = "Provincie · Bouw" })] as [(String, (inout Archief.Claudevraag) -> Void)] { #expect(o.fout(w, f).contains("kan niet")) }
    #expect(try o.vraag("indelen") { $0.indeling = [.init(map: "Provincie · Programma", gesprekken: [los])] }.contains("MISLUKT: deze map kan niet")); #expect(try o.map("Los gesprek 0") == nil)
    // Een nieuwe map die jij of een import in die groep zet, is meteen ook afgeschermd. In een open groep niet.
    let n = try o.a.nieuweMap("Provincie · Tactiek"); #expect(o.a.claude.dicht.contains(n)); let open = try o.a.nieuweMap("Bouw · Dak"); #expect(!o.a.claude.dicht.contains(open))
    try o.lever("z", "Vers", dagen: 1, map: "Provincie · Vers", "Zeppelin twee."); #expect(o.a.verwerkPostvak().fouten.isEmpty); #expect(try o.vraag("zoek") { $0.vraag = "zeppelin" }.hasPrefix("Niets gevonden"))
    var c = o.a.claude; c.zonderMapDicht = true; try o.a.zetClaude(c); #expect(o.fout("zoek") { $0.zonder_map = true }.contains("afgeschermd")); #expect(try !o.vraag("mappen").contains("Zonder map:"))
}

@Test func indelingBlijftNaHerstartEnGaatInEenKeerTerug() throws {
    let o = try Opzet(6); try o.stand(.ordenen); let voor = try o.plaatsen, mappen = try o.a.mappen().map(\.naam)
    let op = "Losse gesprekken indelen"
    _ = try o.vraag("map_maken") { $0.naam = "Hoogeveen"; $0.opdracht = op }; _ = try o.vraag("map_hernoemen") { $0.map = "Bouw"; $0.naam = "Bouwzaken"; $0.opdracht = op }
    let ids = try (0..<6).map { try o.id("Los gesprek \($0)") }, s = try o.id("Sloop school")
    _ = try o.vraag("indelen") { $0.indeling = [.init(map: "Hoogeveen", gesprekken: Array(ids[..<4]) + [s]), .init(map: "Bouwzaken", gesprekken: Array(ids[4...]))]; $0.opdracht = op }
    _ = try o.vraag("indelen") { $0.indeling = [.init(map: "Bouwzaken", gesprekken: [ids[0]])]; $0.opdracht = op }
    let na = try o.plaatsen
    // Herstart, automatisch ordenen en een nieuwe levering uit Krisp veranderen niets meer.
    let b = try Archief(o.p, master: o.master); try b.orden(); try o.lever("bouw", "Sloop school", dagen: 50, map: "Bouw", "De aannemer belt."); try o.lever("los1", "Los gesprek 1", dagen: 2, map: "Bouw", "x")
    #expect(b.verwerkPostvak().fouten.isEmpty); try b.orden(); #expect(try o.plaatsen == na)
    let r = try #require(b.claudeReeksen().first); #expect(try b.claudeReeksen().count == 1); #expect(r.naam == op && r.stappen.count == 10 && r.actief == 10)
    #expect(r.stappen.contains { $0.wat == "Sloop school" && $0.oud == "Bouwzaken" && $0.nieuw == "Hoogeveen" }); #expect(r.stappen.contains { $0.wat == "Map hernoemd" && $0.oud == "Bouw" && $0.nieuw == "Bouwzaken" })
    let u = try b.draaiTerug(reeks: r.id); #expect(u.terug == 10 && u.gebleven == 0); #expect(try o.plaatsen == voor && b.mappen().map(\.naam) == mappen)
    #expect(try b.claudeReeksen()[0].actief == 0); #expect(try b.draaiTerug(reeks: r.id).terug == 0)
}

@Test func terugdraaienLaatEigenWerkStaan() throws {
    let o = try Opzet(4); try o.stand(.ordenen)
    _ = try o.vraag("map_maken") { $0.naam = "Nieuw"; $0.opdracht = "een" }
    let ids = try (0..<3).map { try o.id("Los gesprek \($0)") }; _ = try o.vraag("indelen") { $0.indeling = [.init(map: "Nieuw", gesprekken: ids)]; $0.opdracht = "een" }
    let g = try o.a.gesprekken(), nieuw = try o.a.mappen().first { $0.naam == "Nieuw" }!.id, bouw = try o.a.mappen().first { $0.naam == "Bouw" }!.id
    try o.a.verplaats([g.first { $0.titel == "Los gesprek 0" }!.id], naar: bouw); try o.a.verplaats([g.first { $0.titel == "Los gesprek 3" }!.id], naar: nieuw)
    let r = try o.a.claudeReeksen()[0], u = try o.a.draaiTerug(reeks: r.id)
    // Gesprek 0 koos ik zelf; de map blijft omdat ik er zelf iets in zette.
    #expect(u.terug == 2 && u.gebleven == 2); #expect(try o.map("Los gesprek 0") == "Bouw" && o.map("Los gesprek 1") == nil && o.map("Los gesprek 3") == "Nieuw")
}

@Test func kluisVanVersieZesGaatMee() throws {
    let o = try Opzet(2); try o.a.db.uitvoeren("DROP TABLE claude_wijziging"); try o.a.db.uitvoeren("PRAGMA user_version = 6")
    let b = try Archief(o.p, master: o.master); #expect(try b.db.schemaversie() == Schema.versie && b.claudeReeksen().isEmpty && b.gesprekken().count == 4)
}

@Test(.enabled(if: Vinger.kan)) func touchIdBewaartDeSleutel() throws {
    let o = try Opzet(1); #expect(!Vinger.aan(o.p)); try Vinger.zetAan(o.p, master: o.master, zonderVinger: true); #expect(Vinger.aan(o.p))
    #expect(try Vinger.open(o.p, LAContext()) == o.master)
    let f = o.p.map.appendingPathComponent("touchid.slot"); #expect(try !Data(contentsOf: f).range(of: o.master).map { _ in true }.isSome)
    // In een andere kluis werkt het bestand niet, en na uitzetten ook niet meer.
    let x = try Opzet(1); try FileManager.default.copyItem(at: f, to: x.p.map.appendingPathComponent("touchid.slot")); #expect(throws: (any Error).self) { try Vinger.open(x.p, LAContext()) }
    try Vinger.zetUit(o.p); #expect(throws: (any Error).self) { try Vinger.open(o.p, LAContext()) }
}
private extension Optional { var isSome: Bool { self != nil } }

@Test(.enabled(if: Vrij.kan)) func zonderWachtwoordOpent() throws {
    let o = try Opzet(1), m = o.p.map.deletingLastPathComponent().appendingPathComponent("vrij-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: m) }
    #expect(!Vrij.aan(o.p, in: m)); try Vrij.zetAan(o.p, in: m, master: o.master); #expect(Vrij.aan(o.p, in: m)); #expect(try Vrij.open(o.p, in: m) == o.master)
    let f = try #require(FileManager.default.contentsOfDirectory(at: m, includingPropertiesForKeys: nil).first); #expect(try Data(contentsOf: f).range(of: o.master) == nil && !String(decoding: Data(contentsOf: f), as: UTF8.self).contains(o.master.base64EncodedString()))
    // Een andere kluis heeft er niets aan, en na uitzetten werkt het niet meer.
    let x = try Opzet(1); #expect(!Vrij.aan(x.p, in: m)); #expect(throws: (any Error).self) { try Vrij.open(x.p, in: m) }
    try Vrij.zetUit(o.p, in: m); #expect(!Vrij.aan(o.p, in: m)); #expect(throws: (any Error).self) { try Vrij.open(o.p, in: m) }
}
