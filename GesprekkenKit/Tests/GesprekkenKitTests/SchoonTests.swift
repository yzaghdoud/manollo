import Testing
import Foundation
@testable import GesprekkenKit

/// Ruis die aan en uit gaat als spraak, zodat het filter niets heeft aan een vaste toon.
private func praat(_ sec: Double, _ zaad: Int, maat: Double = 24000) -> [Float] {
    var g = SystemRandomNumberGenerator(), v: Float = 0
    return (0..<Int(sec * maat)).map { i in v = 0.8 * v + 0.2 * .random(in: -1...1, using: &g); let t = Double(i) / maat; return v * Float(max(0, sin(2 * .pi * (1.3 + 0.2 * Double(zaad)) * t + Double(zaad)))) }
}
private func kamer(_ x: [Float], _ tik: [(Int, Float)]) -> [Float] { var u = [Float](repeating: 0, count: x.count); for (d, g) in tik { for i in d..<x.count { u[i] += g * x[i - d] } }; return u }
private func db(_ x: ArraySlice<Float>) -> Double { 10 * log10(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count) + 1e-12) }
private func schoon(_ m: [Float], _ x: [Float], _ k: Schoonmaak.Keuze, hz: Double = 24000, stap: Int = 441) throws -> (mic: [Float], anderen: [Float]) {
    let s = Schoonmaak(k); var a: [Float] = [], b: [Float] = [], p = 0
    while p < m.count { let q = min(m.count, p + stap), r = try s.neem(mic: Array(m[p..<q]), anderen: Array(x[p..<q]), hz: hz); a += r.mic; b += r.anderen; p = q }
    let r = try s.rest(); a += r.mic; b += r.anderen; let d = Int((s.achter * 24000).rounded()); #expect(a.count == b.count); return (Array(a[d...]), Array(b[d...]))
}

@Test func echoGaatErUitEnJeStemBlijft() throws {
    let ander = praat(24, 1), ik = praat(24, 2).enumerated().map { $0.offset >= 12 * 24000 && $0.offset < 18 * 24000 ? $0.element : 0 } // van 12 tot 18 s praat ik erdoorheen
    let een = [(800, Float(0.5)), (1300, -0.25), (2600, 0.1)], echo = kamer(ander, een), mic = zip(ik, echo).map { $0 + $1 }
    let u = try schoon(mic, ander, .init(echo: true, ruis: false))
    func t(_ a: Int, _ b: Int) -> Range<Int> { a * 24000..<b * 24000 }
    #expect(db(mic[t(6, 11)]) - db(u.mic[t(6, 11)]) > 25, "echo"); #expect(db(mic[t(20, 24)]) - db(u.mic[t(20, 24)]) > 25, "echo na door elkaar praten")
    let mijn = ik[t(13, 17)], over = u.mic[t(13, 17)], fout = zip(mijn, over).map { $0 - $1 }; #expect(db(mijn) - db(fout[...]) > 8, "mijn stem is veranderd: \(db(mijn) - db(fout[...]))")
    // De anderen veranderen niet, en blijven gelijk lopen met de microfoon.
    #expect(zip(ander[t(5, 6)], u.anderen[t(5, 6)]).allSatisfy { abs($0 - $1) < 0.001 })
}
@Test func zonderComputergeluidBlijftDeMicrofoonHeel() throws {
    let ik = praat(8, 3), u = try schoon(ik, .init(repeating: 0, count: ik.count), .init(echo: true, ruis: false)), r = 2 * 24000..<7 * 24000
    #expect(db(ik[r]) - db(zip(ik[r], u.mic[r]).map { $0 - $1 }[...]) > 40)
}
@Test func anderePlekInDeKamerLeertHijOpnieuw() throws {
    let ander = praat(30, 1), a = kamer(ander, [(800, 0.5), (1300, -0.25)]), b = kamer(ander, [(1500, 0.45), (2100, 0.3)]), mic = Array(a[..<(15 * 24000)] + b[(15 * 24000)...])
    let u = try schoon(mic, ander, .init(echo: true, ruis: false)), r = 23 * 24000..<30 * 24000
    #expect(db(mic[r]) - db(u.mic[r]) > 18, "\(db(mic[r]) - db(u.mic[r]))")
}
@Test func ruisfilterDemptEnHoudtDeTijdGelijk() throws {
    let ruis = (0..<(10 * 48000)).map { _ in Float.random(in: -0.1...0.1) }, niets = [Float](repeating: 0, count: ruis.count)
    let uit = try schoon(ruis, niets, .init(echo: true, ruis: false), hz: 48000, stap: 512), aan = try schoon(ruis, niets, .init(echo: true, ruis: true), hz: 48000, stap: 512), r = 4 * 24000..<9 * 24000
    #expect(db(uit.mic[r]) - db(aan.mic[r]) > 9, "\(db(uit.mic[r]) - db(aan.mic[r]))"); #expect(abs(aan.mic.count - 10 * 24000) < 1600)
}
@Test func doorgevenBlijftGelijkMetTweeKlokken() throws {
    // De microfoon loopt 0,02% sneller dan de uitvoer; veel meer dan echte apparaten verschillen. Tien minuten lang.
    let d = Doorgeef(); var fase = 0.0, in24 = 0.0, uit = [Float](repeating: 0, count: 512), stilte = 0, sprong: Float = 0, vorige: Float = 0, meest = 0
    for r in 0..<56_250 {
        in24 += 256 * 1.0002; let k = Int(in24); in24 -= Double(k)
        d.geef((0..<k).map { _ in fase += 2 * .pi * 300 / 24000; return Float(0.3 * sin(fase)) })
        uit.withUnsafeMutableBufferPointer { d.neem($0.baseAddress!, 512) }
        if r > 20 { if uit.allSatisfy({ $0 == 0 }) { stilte += 1 }; for v in uit { sprong = max(sprong, abs(v - vorige)); vorige = v }; meest = max(meest, d.klaarLiggend) } else { vorige = uit[511] }
    }
    #expect(stilte == 0); #expect(sprong < 0.02, "tik hoorbaar: \(sprong)"); #expect(meest < 4000, "vertraging loopt op: \(meest)")
}
