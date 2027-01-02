import CryptoKit
import Foundation
import Network
import Testing
@testable import GesprekkenKit
import Overdracht

private let ww = "een lang testwachtwoord"
private func plek() throws -> Plek { let p = Plek(map: FileManager.default.temporaryDirectory.appendingPathComponent("gesprekken-test-\(UUID().uuidString)")); try p.maakMappen(); return p }
private func tijdelijk(_ e: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + e) }

/// Zoals de iPhone het doet: alleen met de openbare sleutel, zonder kluis.
private func neemOp(_ pub: Data, seconden: Int, af: Bool = true) throws -> (id: String, bestand: URL) {
    let id = Opnames.nieuweId(), g = tijdelijk("gspa"), o = try Opnamebestand(g); var p = Pakket(bronId: id, titel: "Overleg aan tafel", start: .now, duur: 0)
    p.bron = "opname"; p.audio = .init(bestand: id + ".gspa", sleutel: o.sleutel, lengte: 0, uti: AudioSoort.opname)
    let begin = try Zegel.maak(p, openbaar: pub)
    for _ in 0..<seconden { let x = (0..<48000).map { _ in Float.random(in: -0.3...0.3) }; try o.voegToe(mic: x, anderen: x, hz: 48000) }
    if af { try o.sluit(); p.duur = o.duur; p.audio?.lengte = o.lengte }
    let u = tijdelijk(Inlevering.extensie)
    try Inlevering.maak(id, soort: af ? .klaar : .lopend, pakket: af ? Zegel.maak(p, openbaar: pub) : begin, geluid: g, openbaar: pub, naar: u)
    return (id, u)
}

@Test func opnameVanDeIphoneKomtAan() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), o = try neemOp(KluisMeta.openbaar(p), seconden: 20)
    #expect(try !Data(contentsOf: o.bestand).contains(Data("Overleg".utf8)))
    // De kluis is hier nog op slot.
    #expect(try Ontvangst.neemAan(o.bestand, plek: p) == .klaar); #expect(try Ontvangst.neemAan(o.bestand, plek: p) == .klaar)
    let a = try Archief(p, master: n.master), r = a.verwerkPostvak(); #expect(r.nieuw == 1 && r.fouten.isEmpty, "\(r.fouten)")
    let g = try a.gesprekken(); #expect(g.count == 1 && g[0].titel == "Overleg aan tafel" && abs(g[0].duur - 20) < 0.2 && g[0].heeftAudio)
    // Nog een keer oversturen maakt geen tweede gesprek.
    try Ontvangst.neemAan(o.bestand, plek: p); #expect(a.verwerkPostvak().fouten.isEmpty); #expect(try a.gesprekken().count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: p.postvak.path).isEmpty)
}

@Test func afgebrokenIphoneopnameWordtGered() throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), o = try neemOp(KluisMeta.openbaar(p), seconden: 90, af: false)
    #expect(try Ontvangst.neemAan(o.bestand, plek: p) == .lopend)
    let a = try Archief(p, master: n.master); #expect(a.redOpnames(behalve: nil) == 1); #expect(a.verwerkPostvak().fouten.isEmpty)
    let g = try a.gesprekken(); #expect(g.count == 1 && g[0].duur > 70 && g[0].duur <= 91, "\(g.map(\.duur))")
}

@Test func beschadigdOfVanEenAnderWordtGeweigerd() throws {
    let p = try plek(); _ = try Kluis.maak(p, wachtwoord: ww)
    let o = try neemOp(KluisMeta.openbaar(p), seconden: 8), heel = try Data(contentsOf: o.bestand)
    func weiger(_ d: Data) throws -> Bool { let u = tijdelijk("manollo"); try d.write(to: u); do { try Ontvangst.neemAan(u, plek: p); return false } catch { return true } }
    for i in [0, 6, 9, 15, 20, 300, heel.count / 2, heel.count - 1] { var d = heel; d[i] ^= 1; #expect(try weiger(d), "byte \(i)") }
    for n in [0, 10, 60, 400, heel.count / 2, heel.count - 1] { #expect(try weiger(Data(heel.prefix(n))), "lengte \(n)") }
    #expect(try weiger(heel + Data([0]))); #expect(try weiger(Data("zomaar een tekst".utf8)))
    let ander = try neemOp(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, seconden: 2); #expect(throws: Fout.self) { try Ontvangst.neemAan(ander.bestand, plek: p) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: p.postvak.path).isEmpty)
}

@Test func koppelcode() throws {
    let s = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, k = Koppelcode(sleutel: s, mac: "MacBook van Sam", geheim: nil), n = Koppelcode(sleutel: s, mac: "MacBook van Sam", geheim: Koppelcode.nieuwGeheim())
    #expect(Koppelcode(k.tekst) == k); #expect(Koppelcode(n.tekst) == n)
    for t in ["", "https://voorbeeld.nl", "MANOLLO1 ", "MANOLLO1 abc Mac", "MANOLLO2 " + k.tekst.dropFirst(9), "MANOLLO3 " + n.tekst.dropFirst(9)] { #expect(Koppelcode(t) == nil) }
}

// MARK: Over het netwerk

extension Inleverbak: Bak {}

/// Een echte lijn over deze Mac zelf, met hetzelfde geheim of juist niet.
private func lijn(_ geheim: Data, _ bak: Inleverbak, zelfde: Bool = true) async throws -> (Luisteraar, Lijn) {
    let l = try Luisteraar(geheim: geheim, bak: bak, adverteer: false); let poort = try await l.begin()
    return (l, Lijn(.hostPort(host: "127.0.0.1", port: .init(rawValue: poort)!), geheim: zelfde ? geheim : Koppelcode.nieuwGeheim()))
}
private func bak(_ p: Plek) -> Inleverbak { Inleverbak(map: tijdelijk("bak"), plek: { p }) }

@Test func opnameGaatVanzelfOverHetNetwerk() async throws {
    let p = try plek(), n = try Kluis.maak(p, wachtwoord: ww), g = Koppelcode.nieuwGeheim(), b = bak(p), (l, v) = try await lijn(g, b); defer { l.stop() }
    try await v.open()
    let een = try neemOp(KluisMeta.openbaar(p), seconden: 30), twee = try neemOp(KluisMeta.openbaar(p), seconden: 12, af: false)
    #expect(try await Zender.stuur(een.bestand, over: v) == .klaar); #expect(try await Zender.stuur(twee.bestand, over: v) == .klaar)
    // Nog eens aanbieden hoeft niet opnieuw over de lijn.
    #expect(try await b.begin(.init(een.bestand)).0 == .klaar)
    let a = try Archief(p, master: n.master); #expect(a.redOpnames(behalve: nil) == 1); #expect(a.verwerkPostvak().fouten.isEmpty); #expect(try a.gesprekken().count == 2)
}

@Test func afgebrokenOverdrachtGaatVerder() async throws {
    let p = try plek(); _ = try Kluis.maak(p, wachtwoord: ww); let g = Koppelcode.nieuwGeheim(), b = bak(p), o = try neemOp(KluisMeta.openbaar(p), seconden: 90), heel = try Data(contentsOf: o.bestand), vr = try Inlevering.Vraag(o.bestand)
    #expect(await b.begin(vr) == (.gaVerder, 0)); let half = heel.count / 2
    #expect(await b.stuk(vr.som, 0, heel.prefix(half)))
    // Niet op de goede plek, te veel, of nooit aangekondigd: dat komt er niet in.
    #expect(await !b.stuk(vr.som, 0, heel.prefix(10))); #expect(await !b.stuk(vr.som, Int64(half), heel + heel)); #expect(await !b.stuk(Data(repeating: 1, count: 32), 0, Data([1])))
    #expect(await b.einde(vr.som) != .klaar)
    let (l, v) = try await lijn(g, b); defer { l.stop() }; try await v.open()
    var eerst: Double?; #expect(try await Zender.stuur(o.bestand, over: v) { d in if eerst == nil { eerst = d } } == .klaar); #expect((eerst ?? 0) > 0.49, "\(eerst ?? 0)")
    #expect(try FileManager.default.contentsOfDirectory(atPath: p.postvak.path).count == 2)
}

@Test func vreemdeIphoneKomtErNietIn() async throws {
    let p = try plek(); _ = try Kluis.maak(p, wachtwoord: ww); let g = Koppelcode.nieuwGeheim(), (l, v) = try await lijn(g, bak(p), zelfde: false); defer { l.stop() }
    await #expect(throws: (any Error).self) { try await v.open(wacht: 4) }
    // Ook zonder versleuteling niet.
    let kaal = NWConnection(to: .hostPort(host: "127.0.0.1", port: .init(rawValue: l.poort)!), using: .tcp); kaal.start(queue: .global()); kaal.send(content: Data(repeating: 65, count: 400), completion: .idempotent)
    let d: Data? = await withCheckedContinuation { c in kaal.receive(minimumIncompleteLength: 1, maximumLength: 100) { d, _, _, _ in c.resume(returning: d) } }
    #expect((d?.count ?? 0) < 60); kaal.cancel()
    #expect(try FileManager.default.contentsOfDirectory(atPath: p.postvak.path).isEmpty)
    #expect(Overdracht.naam(g) != Overdracht.naam(Koppelcode.nieuwGeheim()))
}

@Test func gekoppeldMaarMetOnzin() async throws {
    let p = try plek(); _ = try Kluis.maak(p, wachtwoord: ww); let g = Koppelcode.nieuwGeheim(), b = bak(p), (l, v) = try await lijn(g, b); defer { l.stop() }; try await v.open()
    let ander = try neemOp(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, seconden: 2); #expect(try await Zender.stuur(ander.bestand, over: v) == .andereKluis)
    let o = try neemOp(KluisMeta.openbaar(p), seconden: 8); var d = try Data(contentsOf: o.bestand); d[d.count / 2] ^= 1; try d.write(to: o.bestand)
    #expect(try await Zender.stuur(o.bestand, over: v) == .beschadigd)
    let k = Inlevering.kenmerk(try KluisMeta.openbaar(p)), som = Data(repeating: 7, count: 32)
    for x in [Inlevering.Vraag(id: "../weg", kluis: k, som: som, grootte: 900), .init(id: "a", kluis: k, som: Data([1]), grootte: 900), .init(id: "a", kluis: k, som: som, grootte: -1), .init(id: "a", kluis: k, som: som, grootte: .max)] { #expect(await b.begin(x).0 == .beschadigd) }
    #expect(await Inleverbak(map: tijdelijk("bak"), plek: { nil }).begin(.init(id: "a", kluis: k, som: som, grootte: 900)).0 == .nietNu)
    #expect(try FileManager.default.contentsOfDirectory(atPath: p.postvak.path).isEmpty)
}
