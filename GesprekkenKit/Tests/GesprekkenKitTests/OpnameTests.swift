import Testing
import Foundation
import CryptoKit
@testable import GesprekkenKit

private let ww = "een lang testwachtwoord"
private func plek() throws -> Plek { let p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)")); try p.maakMappen(); return p }

/// Sinus met een eigen toon per kant, zodat te horen is wat waar terechtkomt.
private func toon(_ hz: Double, _ n: Int, maat: Double, vanaf: Int = 0) -> [Float] { (0..<n).map { Float(0.3 * sin(2 * .pi * hz * Double($0 + vanaf) / maat)) } }
/// Hoe sterk een toon in het geluid zit.
private func sterkte(_ x: ArraySlice<Float>, _ hz: Double, maat: Double) -> Double {
    var s = 0.0, c = 0.0; for (i, v) in x.enumerated() { s += Double(v) * sin(2 * .pi * hz * Double(i) / maat); c += Double(v) * cos(2 * .pi * hz * Double(i) / maat) }
    return 2 * (s * s + c * c).squareRoot() / Double(x.count)
}

@Test func opnameSchrijvenEnLezen() throws {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gspa"), o = try Opnamebestand(u)
    // Eerst een microfoon van 48 kHz, dan even weg, dan een koptelefoon van 16 kHz.
    for i in 0..<400 { try o.voegToe(mic: toon(440, 2400, maat: 48000, vanaf: i * 2400), anderen: toon(1000, 2400, maat: 48000, vanaf: i * 2400), hz: 48000) }
    try o.stilte(3)
    for i in 0..<200 { try o.voegToe(mic: toon(440, 800, maat: 16000, vanaf: i * 800), anderen: toon(1000, 800, maat: 16000, vanaf: i * 800), hz: 16000) }
    try o.sluit()
    #expect(abs(o.duur - 33) < 0.1)
    let l = try AudioLezer(u, sleutel: o.sleutel), kop = try l.lees(vanaf: 0, aantal: 16)
    #expect(AudioSoort.uti(kop) == AudioSoort.opname); #expect(try !Data(contentsOf: u).contains(kop.prefix(7)))
    let g = try Geluid(l, uti: AudioSoort.opname)
    #expect(abs(g.duur - 33) < 0.3)
    // Spoelen komt op de juiste plek uit, en beide kanten zijn te horen.
    for t in [5.0, 18, 28] { let x = try g.lees(vanaf: t, duur: 1); #expect(x.count == 16000); for h in [440.0, 1000] { #expect(sterkte(x[...], h, maat: 16000) > 0.1, "toon \(h) op \(t)") } }
    #expect(try g.lees(vanaf: 21, duur: 1).allSatisfy { abs($0) < 0.01 })
}

@Test func afgebrokenOpnameIsTeRedden() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), id = Opnames.nieuweId(), pub = try KluisMeta.openbaar(p)
    let o = try Opnamebestand(p.postvak.appendingPathComponent(id + ".gspa"))
    var k = Pakket(bronId: id, titel: "Overleg", start: .now, duur: 0); k.bron = "opname"; k.audio = .init(bestand: id + ".gspa", sleutel: o.sleutel, lengte: 0, uti: AudioSoort.opname)
    try Opnames.begin(k, plek: p, openbaar: pub)
    for i in 0..<1200 { try o.voegToe(mic: (0..<2400).map { _ in .random(in: -0.3...0.3) }, anderen: toon(1000, 2400, maat: 24000, vanaf: i * 2400), hz: 24000) }
    // Geen sluit(): alsof de stroom uitviel.
    let a = try Archief(p, master: n.master)
    #expect(a.redOpnames(behalve: id) == 0) // Een opname die nog loopt, blijft met rust.
    #expect(a.redOpnames(behalve: nil) == 1); #expect(a.verwerkPostvak().fouten.isEmpty)
    let g = try a.gesprekken(); #expect(g.count == 1 && g[0].heeftAudio && !g[0].heeftTranscript && g[0].duur > 95 && g[0].duur <= 121, "\(g.map(\.duur))")
    #expect(try a.nogUitTeSchrijven() == [g[0].id])
    let over = try FileManager.default.contentsOfDirectory(atPath: p.postvak.path); #expect(over.isEmpty, "\(over)")
    #expect(a.redOpnames(behalve: nil) == 0)
}

@Test func herkentHetBeginEnEindeVanEenGesprek() {
    func loop(_ w: inout Overlegwacht, _ van: Int, _ tot: Int, _ a: [Overlegwacht.App]) -> [String] { (van..<tot).compactMap { t in w.kijk(a, op: Double(t)).map { "\(t) \($0)" } } }
    let teams = "com.microsoft.teams2", chrome = "com.google.Chrome"
    var w = Overlegwacht()
    #expect(loop(&w, 0, 30, [.init(id: "com.electron.wispr-flow", mic: true, geluid: false)]).isEmpty) // dicteren
    #expect(loop(&w, 30, 60, [.init(id: teams, mic: false, geluid: true)]).isEmpty) // rinkelen
    #expect(loop(&w, 60, 70, [.init(id: teams, mic: true, geluid: true)]) == ["64 begonnen(\"\(teams)\")"])
    #expect(loop(&w, 70, 2000, [.init(id: teams, mic: false, geluid: true)]).isEmpty) // gedempt
    #expect(loop(&w, 2000, 2005, [.init(id: teams, mic: false, geluid: false)]).isEmpty); #expect(loop(&w, 2005, 2010, [.init(id: teams, mic: true, geluid: true)]).isEmpty) // even van koptelefoon gewisseld
    #expect(loop(&w, 2010, 2030, []) == ["2018 voorbij(\"\(teams)\")"])
    #expect(loop(&w, 2030, 2040, [.init(id: chrome, mic: true, geluid: true)]).count == 1)
    #expect(loop(&w, 2040, 2400, [.init(id: chrome, mic: false, geluid: true)]) == ["2220 voorbij(\"\(chrome)\")"]) // daarna een filmpje
}
