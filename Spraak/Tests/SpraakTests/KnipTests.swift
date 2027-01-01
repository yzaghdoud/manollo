import Testing
@testable import Spraak

@Test func stilteWordtOvergeslagen() {
    let k = Knippen.blokken([Beurt(10, 14, 1), Beurt(60, 65, 2)], duur: 100)
    #expect(k.count == 2); #expect(abs(k[0].start - 9.7) < 0.01 && abs(k[1].eind - 65.3) < 0.01)
}
@Test func langeSpraakBlijftOnderDeGrens() {
    let b = (0..<60).map { Beurt(Double($0) * 10, Double($0) * 10 + 9.9, $0 % 2 + 1) } + [Beurt(700, 900, 3)]
    let k = Knippen.blokken(b, duur: 1000)
    #expect(k.allSatisfy { $0.eind - $0.start <= 34.01 && $0.eind > $0.start })
    for (a, c) in zip(k, k.dropFirst()) { #expect(c.start >= a.eind) }
    // Alles waarin gesproken wordt zit in een blok.
    for x in b { #expect(stride(from: x.start, to: x.eind, by: 0.5).allSatisfy { t in k.contains { $0.start <= t && t <= $0.eind } }) }
}
@Test func geenSpraakGeenBlokken() { #expect(Knippen.blokken([], duur: 50).isEmpty); #expect(Knippen.stukken([], []).isEmpty) }
@Test func woordenKrijgenDeJuisteSpreker() {
    let w = Uitschrijver.verdeel("Goedemorgen allemaal welkom.", 0, 3) + Uitschrijver.verdeel("Dank je wel.", 3.5, 5)
    let s = Knippen.stukken(w, [Beurt(0, 3.1, 1), Beurt(3.4, 5, 2)])
    #expect(s.map(\.spreker) == [1, 2]); #expect(s.map(\.tekst) == ["Goedemorgen allemaal welkom.", "Dank je wel."])
}
@Test func geenWoordGaatVerloren() {
    let w = (0..<3000).map { Woord(Double($0) * 0.3, Double($0) * 0.3 + 0.28, $0 % 11 == 10 ? "w\($0)." : "w\($0)") }
    let s = Knippen.stukken(w, (0..<90).map { Beurt(Double($0) * 10, Double($0) * 10 + 11, $0 % 3 + 1) })
    #expect(s.map(\.tekst).joined(separator: " ") == w.map(\.tekst).joined(separator: " ")); #expect(s.allSatisfy { $0.tekst.count < 900 })
}
@Test func verschil() {
    #expect(Verschil.deel("Dat is één goed idee.", "dat is een goed idee") == 0)
    #expect(Verschil.deel("een twee drie vier", "een twee vijf vier") == 0.25); #expect(Verschil.deel("", "") == 0)
}
@Test func vergelijkingLegtPassagesNaastElkaar() {
    let zin = (0..<400).map { $0 % 10 == 9 ? "woord\($0)." : "woord\($0)" }
    let a = zin.enumerated().map { Woord(Double($0) * 0.5, Double($0) * 0.5 + 0.4, $1) }
    // Dezelfde woorden vier seconden later, met een ander woord en zonder leestekens.
    var b = a.map { Woord($0.start + 4, $0.eind + 4, $0.tekst.replacingOccurrences(of: ".", with: "")) }; b[100].tekst = "anders"
    let v = Vergelijking([a, b, []], duur: 210)
    #expect(v.passages.count > 8 && v.passages.allSatisfy { $0.cellen.count == 3 && $0.cellen[2].isEmpty })
    #expect(v.passages.flatMap { $0.cellen[0].map(\.tekst) }.joined(separator: " ") == zin.joined(separator: " "))
    #expect(v.passages.flatMap { $0.cellen[1].map(\.tekst) }.joined(separator: " ") == b.map(\.tekst).joined(separator: " "))
    #expect(v.passages.flatMap { $0.cellen[1].filter(\.anders).map(\.tekst) } == ["anders"]); #expect(v.verschil[1] == 1.0 / 400)
}

@Test func lettergrepenWordenWoorden() {
    let w = Uitschrijver.plak([("G", 0.1, 0.2), ("oed", 0.2, 0.3), ("▁", 0.3, 0.4), ("all", 0.5, 0.6), (",", 0.6, 0.7), ("▁da", 0.8, 0.9), ("g", 0.9, 1)])
    #expect(w == [Woord(0.1, 0.3, "Goed"), Woord(0.5, 0.7, "all,"), Woord(0.8, 1, "dag")])
}

@Test func perBeurtKniptBijElkeWisseling() {
    let b = [Beurt(0, 5, 1), Beurt(5.2, 8, 2), Beurt(8.1, 8.9, 2), Beurt(8.5, 11, 1), Beurt(20, 60, 2)], k = Knippen.blokken(b, duur: 61, perBeurt: true)
    #expect(k.first!.eind > 5 && k.first!.eind < 5.2); #expect(k.allSatisfy { $0.eind - $0.start <= 16.1 })
    #expect(zip(k, k.dropFirst()).allSatisfy { $0.eind <= $1.start + 0.001 }) // niets dubbel
    for t in stride(from: 0.1, to: 60, by: 0.1) where b.contains(where: { $0.start <= t && $0.eind >= t }) { #expect(k.contains { $0.start <= t + 0.05 && $0.eind >= t - 0.05 }, "gat op \(t)") }
}
