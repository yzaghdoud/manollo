import CryptoKit
import Foundation
import Network
import Overdracht
import Teruglezen
import Testing
@testable import GesprekkenKit

private func tijdelijk() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("lezen-test-" + UUID().uuidString) }
private func kluis(_ n: Int = 3) throws -> Archief {
    let p = Plek(map: tijdelijk()); try p.maakMappen(); let k = try Kluis.maak(p, wachtwoord: "een lang testwachtwoord"), a = try Archief(p, master: k.master)
    for i in 0..<n {
        var x = Pakket(bronId: "krisp-\(i)", titel: "Geheim overleg \(i)", start: Date(timeIntervalSinceNow: Double(-i) * 86400), duur: 600)
        x.alineas = [.init(start: 1, spreker: "Karin", tekst: "De steigers staan er vanaf week zes."), .init(start: 200, spreker: "Erik", tekst: "Dan bel ik de aannemer.")]
        try Postvak.leverIn(x, plek: p, openbaar: KluisMeta.openbaar(p))
    }
    let r = a.verwerkPostvak(); #expect(r.nieuw == n && r.fouten.isEmpty, "\(r.fouten)"); return a
}
private func alles(_ u: URL) -> [String: Data] { Dictionary(uniqueKeysWithValues: ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []).map { ($0.lastPathComponent, (try? Data(contentsOf: $0)) ?? Data()) }) }
private func antwoord(_ b: Leesbak, _ v: Leesvraag) throws -> Leesantwoord { try JSONDecoder().decode(Leesantwoord.self, from: #require(b.antwoord(v))) }

@Test func iphoneLeestPasNaAkkoord() async throws {
    let a = try kluis(), m = tijdelijk(), b = Leesbak(map: m), telefoon = P256.KeyAgreement.PrivateKey(), o = telefoon.publicKey.x963Representation, id = Inlevering.kenmerk(try KluisMeta.openbaar(a.plek))
    _ = id; let kl = try KluisMeta.openbaar(a.plek), g = Koppelcode.nieuwGeheim()
    let l = try Luisteraar(geheim: g, bak: Inleverbak(map: tijdelijk(), lezen: b, plek: { nil }), adverteer: false); let poort = try await l.begin(); defer { l.stop() }
    let v = Lijn(.hostPort(host: "127.0.0.1", port: .init(rawValue: poort)!), geheim: g); try await v.open()
    // Gekoppeld is niet genoeg.
    #expect(try await Zender.meld(o, naam: "iPhone van Sam", over: v) == .wacht); #expect(try await Zender.lijst(over: v) == nil); #expect(try b.werkBij(a) == 0); #expect(alles(m).isEmpty)
    let vr = try #require(b.verzoek); #expect(vr.naam == "iPhone van Sam"); try b.keurGoed(vr, a)
    guard case .goed(let pakje) = try await Zender.meld(o, naam: "x", over: v) else { Issue.record("niet goedgekeurd"); return }
    let k = try Leessleutel.uitgepakt(pakje, met: telefoon, kluis: kl), lijst = try #require(try await Zender.lijst(over: v)); #expect(lijst.klopt(k.lijstsleutel) && lijst.namen.count == 3 && !lijst.uit)
    var titels: [String] = []; for n in lijst.namen { let x = try k.open(n, try #require(try await Zender.stuk(n, over: v))); titels.append(x.titel); #expect(x.zinnen.count == 2 && x.mensen.map(\.naam) == ["Karin", "Erik"] && x.zinnen[1].wie == 1) }
    #expect(titels.sorted() == ["Geheim overleg 0", "Geheim overleg 1", "Geheim overleg 2"])
    // Een andere iPhone of een andere kluis krijgt de sleutel niet open, en op de schijf is niets leesbaar.
    #expect(throws: (any Error).self) { try Leessleutel.uitgepakt(pakje, met: P256.KeyAgreement.PrivateKey(), kluis: kl) }; #expect(throws: (any Error).self) { try Leessleutel.uitgepakt(pakje, met: telefoon, kluis: Data(repeating: 1, count: 32)) }
    for (n, d) in alles(m) { for w in ["Geheim", "steigers", "Karin"] { #expect(!d.contains(Data(w.utf8)), "\(n)") }; #expect(d.range(of: k.ruw) == nil && !String(decoding: d, as: UTF8.self).contains(k.ruw.base64EncodedString())) }
    for n in ["../kluis.json", "lezer.json", "lijst.json", "", String(repeating: "a", count: 65)] { #expect(b.antwoord(.stuk(n)) == nil) }
}

@Test func nieuweIphoneMoetOpnieuwVragen() throws {
    let a = try kluis(1), b = Leesbak(map: tijdelijk()), een = P256.KeyAgreement.PrivateKey().publicKey.x963Representation, twee = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
    _ = b.antwoord(.meld(openbaar: een, naam: "een")); let oud = try #require(b.verzoek)
    // Tussen tonen en klikken komt een ander: dan telt het akkoord niet.
    _ = b.antwoord(.meld(openbaar: twee, naam: "twee")); #expect(throws: (any Error).self) { try b.keurGoed(oud, a) }; #expect(b.lezer == nil)
    b.weiger(); #expect(try antwoord(b, .meld(openbaar: twee, naam: "twee")) == .geweigerd); #expect(b.verzoek == nil)
    _ = b.antwoord(.meld(openbaar: een, naam: "een")); try b.keurGoed(try #require(b.verzoek), a); #expect(b.lezer?.naam == "een")
    #expect(try antwoord(b, .meld(openbaar: twee, naam: "twee")) == .wacht); #expect(b.antwoord(.meld(openbaar: Data([1, 2, 3]), naam: "onzin")) == nil)
    #expect(Leescode.cijfers(een, kluis: Data([1])) != Leescode.cijfers(twee, kluis: Data([1]))); #expect(Leescode.cijfers(een, kluis: Data([1])).count == 11)
}

@Test func alleenWatVeranderdeGaatOpnieuw() throws {
    let a = try kluis(), m = tijdelijk(), b = Leesbak(map: m), t = P256.KeyAgreement.PrivateKey(); _ = b.antwoord(.meld(openbaar: t.publicKey.x963Representation, naam: "t")); try b.keurGoed(try #require(b.verzoek), a)
    let k = try Leessleutel.uitgepakt(try #require(b.lezer).pakje, met: t, kluis: KluisMeta.openbaar(a.plek)); func lijst() throws -> Leeslijst { try JSONDecoder().decode(Leeslijst.self, from: #require(b.antwoord(.lijst))) }
    let eerst = try lijst(), voor = alles(m); #expect(try b.werkBij(a) == 0); #expect(alles(m) == voor)
    let g = try a.gesprekken(); try a.hernoem(g[0].id, "Andere naam"); #expect(try b.werkBij(a) == 2); let na = try lijst()
    #expect(Set(na.namen).intersection(eerst.namen).count == 2 && na.teller > eerst.teller); #expect(try na.namen.map { try k.open($0, #require(b.antwoord(.stuk($0)))).titel }.contains("Andere naam"))
    // Weg op de Mac is weg op de iPhone.
    try a.naarPrullenbak([g[1].id]); try b.werkBij(a); #expect(try lijst().namen.count == 2)
    // Na opnieuw starten, en met de kluis op slot, ligt alles nog klaar.
    #expect(Leesbak(map: m).lezer == b.lezer); #expect(Leesbak(map: m).antwoord(.lijst) == b.antwoord(.lijst))
    try b.zetUit(a); let uit = try lijst(); #expect(uit.uit && uit.namen.isEmpty && uit.klopt(k.lijstsleutel)); #expect(alles(m).count == 1 && b.lezer == nil && a.leessleutel == nil)
}

@Test func namaakEnBeschadigdTeltNiet() throws {
    let k = Leessleutel.nieuw(), x = Leesgesprek(id: "a", titel: "t", start: .now, duur: 1, map: nil, opname: nil, kort: "", notities: "", mensen: [], zinnen: [], taken: []), (n, pak) = try k.dicht(x), d = try pak(); #expect(try k.open(n, d).id == "a")
    for i in [0, 12, d.count / 2, d.count - 1] { var q = d; q[i] ^= 1; #expect(throws: (any Error).self) { try k.open(n, q) } }
    // Een ander gesprek onder deze naam zetten lukt ook niet.
    #expect(throws: (any Error).self) { try k.open(String(n.reversed()), d) }; #expect(throws: (any Error).self) { try Leessleutel.nieuw().open(n, d) }
    let l = Leeslijst(teller: 5, namen: [n], sleutel: k.lijstsleutel); #expect(l.klopt(k.lijstsleutel)); #expect(!l.klopt(Leessleutel.nieuw().lijstsleutel))
    #expect(!Leeslijst(teller: 9, namen: [], uit: true, sleutel: Data(repeating: 0, count: 32)).klopt(k.lijstsleutel)); #expect(!Leeslijst(teller: 9, namen: ["../x"], sleutel: k.lijstsleutel).klopt(k.lijstsleutel))
}

@Test func andereKluisDeeltNietsUit() throws {
    let a = try kluis(1), c = try kluis(1), m = tijdelijk(), b = Leesbak(map: m); _ = b.antwoord(.meld(openbaar: P256.KeyAgreement.PrivateKey().publicKey.x963Representation, naam: "t")); try b.keurGoed(try #require(b.verzoek), a)
    try b.werkBij(c); #expect(b.lezer == nil && alles(m).isEmpty)
}

@Test func spreekbalk() {
    func g(_ z: [(Int?, Double)], _ d: Double) -> [Int?] { Leesgesprek(id: "", titel: "", start: .now, duur: d, map: nil, opname: nil, kort: "", notities: "", mensen: [], zinnen: z.map { .init(wie: $0.0, start: $0.1, tekst: "") }, taken: []).balk(10).flatMap { s in Array(repeating: s.wie, count: s.breed) } }
    #expect(g([(0, 0), (1, 50)], 100) == [0, 0, 0, 0, 0, 1, 1, 1, 1, 1]); #expect(g([], 100) == []); #expect(g([(nil, 0)], 0).count == 10); #expect(g([(0, 0), (1, 0), (0, 0)], 10).count == 10)
}
