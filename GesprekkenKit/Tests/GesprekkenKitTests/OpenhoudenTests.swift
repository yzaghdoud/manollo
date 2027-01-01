import Testing
import Foundation
@testable import GesprekkenKit

@Test func kluisBlijftAchtUurOpen() {
    let t = ContinuousClock.now; func na(_ uur: Double) -> ContinuousClock.Instant { t + .seconds(uur * 3600) }
    var o = Openhouden(uren: 0); o.geopend(t)
    #expect(o.rest(t) == nil && !o.moetDicht(stil: 60, na: 15, t) && o.moetDicht(stil: 901, na: 15, t)); o.weg = true; #expect(o.moetDicht(stil: 0, na: 15, t))
    for n in [8, 12] {
        o = Openhouden(uren: n); #expect(o.rest(t) == nil); o.geopend(t); let e = Double(n)
        // Stil, scherm op slot of slapen: blijft open tot de tijd om is.
        #expect(!o.moetDicht(stil: 30_000, na: 5, na(e - 0.01))); o.weg = true; #expect(!o.moetDicht(stil: 30_000, na: 5, na(e - 0.01))); #expect(o.moetDicht(stil: 0, na: 240, na(e + 0.01)))
        // Daarna gelden de gewone regels: wie aan het werk is, wordt er niet uitgezet.
        o.weg = false; #expect(!o.moetDicht(stil: 10, na: 15, na(e + 0.01)) && o.moetDicht(stil: 901, na: 15, na(e + 0.01)))
        o.dicht(); #expect(o.rest(na(1)) == nil)
    }
    o = Openhouden(uren: 999); #expect(o.uren == 0); o.kies(8); #expect(o.uren == 8); o.kies(-3); #expect(o.uren == 0)
}
