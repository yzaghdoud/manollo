import Foundation
import TranscribeCpp

/// Houdt bij welk model al in het geheugen staat. Dicteren tijdens het uitschrijven van een overleg kost zo geen tweede keer 2 GB.
enum Modelkast {
    private final class Zwak { weak var m: TranscribeCpp.Model?; init(_ m: TranscribeCpp.Model) { self.m = m } }
    private static let slot = NSLock()
    nonisolated(unsafe) private static var kast: [String: Zwak] = [:]
    static func haal(_ u: URL) throws -> TranscribeCpp.Model {
        try slot.withLock { if let m = kast[u.path]?.m { return m }; let m = try TranscribeCpp.Model(path: u.path); kast[u.path] = Zwak(m); return m }
    }
}

/// Schrijft uit terwijl je nog praat: bij een pauze gaat het stuk ervoor vast naar het model. Zo is ook een lang dictaat na het loslaten snel klaar.
public final class Dicteermotor: @unchecked Sendable {
    private let bron: URL, rij = DispatchQueue(label: "gesprekken.dicteren", qos: .userInitiated), slot = NSLock()
    private var wacht: [Float] = [], beurt = 0
    // Alleen op `rij`.
    private var u: Uitschrijver?, tekst: [String] = [], fout: Error?
    static let maat = Uitschrijver.maat
    public init(_ u: URL) { bron = u }

    /// Laadt het model alvast, zodra je de toets indrukt.
    public func warm() { rij.async { [self] in if u == nil { do { u = try Uitschrijver(bron) } catch { fout = error } } } }
    public func begin() { slot.withLock { beurt += 1; wacht = [] }; rij.async { [self] in tekst = []; fout = nil }; warm() }
    /// 16 kHz mono.
    public func voegToe(_ m: [Float]) {
        let stuk: ([Float], Int)? = slot.withLock {
            wacht += m
            guard let k = Self.knip(wacht) else { return nil }
            let s = Array(wacht[..<k]); wacht.removeFirst(k); return (s, beurt)
        }
        if let (s, b) = stuk { schrijf(s, b) }
    }
    private func schrijf(_ m: [Float], _ b: Int) {
        rij.async { [self] in
            guard slot.withLock({ beurt == b }), Self.spreekt(m) else { return }
            do { if u == nil { u = try Uitschrijver(bron) }; let t = try u!.tekst(m); if !t.isEmpty { tekst.append(t) } } catch { fout = error }
        }
    }
    /// De rest uitschrijven en alles samen teruggeven. Nil als het intussen is afgebroken.
    public func klaar() async throws -> String? {
        let (m, b) = slot.withLock { defer { wacht = [] }; return (wacht, beurt) }; schrijf(m, b)
        return try await withCheckedThrowingContinuation { c in
            rij.async { [self] in
                guard slot.withLock({ beurt == b }) else { return c.resume(returning: nil) }
                if let fout, tekst.isEmpty { return c.resume(throwing: fout) }
                // Viel er een stuk uit, dan is dat te zien.
                c.resume(returning: (tekst + (fout == nil ? [] : ["[niet volledig]"])).joined(separator: " "))
            }
        }
    }
    public func breekAf() { slot.withLock { beurt += 1; wacht = [] } }
    /// Geeft het geheugen vrij.
    public func leeg() { rij.async { [self] in u = nil } }
    /// Voor het afsluiten van de app: wacht tot het model echt weg is.
    public func leegNu() { breekAf(); rij.sync { u = nil } }
    public var geladen: Bool { rij.sync { u != nil } }

    // MARK: Knippen

    static func sterkte(_ m: ArraySlice<Float>) -> Float { m.isEmpty ? 0 : (m.reduce(0) { $0 + $1 * $1 } / Float(m.count)).squareRoot() }
    /// Zonder stem gaat er niets naar het model: dat zou anders woorden kunnen verzinnen.
    static func spreekt(_ m: [Float]) -> Bool {
        let v = maat / 50; guard m.count >= v * 10 else { return false }
        let l = stride(from: 0, to: m.count - v, by: v).map { sterkte(m[$0..<$0 + v]) }.sorted(), stil = l[l.count / 10]
        return l.filter { $0 > max(0.003, min(stil * 2.5, 0.02)) }.count >= 6
    }
    /// Waar een lang stuk mag worden geknipt: de stilste plek, bij voorkeur een echte pauze.
    static func knip(_ m: [Float]) -> Int? {
        let s = Double(m.count) / Double(maat); guard s > 20 else { return nil }
        let v = maat / 50, breed = 20, van = Int(12.0 * Double(maat)), tot = m.count - maat / 2
        let l = stride(from: van, to: tot - v, by: v).map { sterkte(m[$0..<$0 + v]) }; guard l.count > breed else { return nil }
        var som = l[..<breed].reduce(0, +), best = (som, 0)
        for i in breed..<l.count { som += l[i] - l[i - breed]; if som < best.0 { best = (som, i - breed + 1) } }
        let hard = l.sorted()[l.count * 3 / 4]
        guard best.0 / Float(breed) < hard * 0.15 || s > 30 else { return nil }
        return van + (best.1 + breed / 2) * v
    }
}
