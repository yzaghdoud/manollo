import Foundation
import Inleveren
import Network
import Teruglezen

/// De kant van de iPhone.
public enum Zender {
    /// Stuurt één ingepakte opname en wacht tot de Mac zegt dat elke byte klopt.
    public static func stuur(_ u: URL, over l: Lijn, voortgang: (Double) -> Void = { _ in }) async throws -> Inlevering.Antwoord {
        let q = try Inlevering.Vraag(u); try await l.stuurVraag(q)
        var (a, p) = try await l.leesAntwoord(); guard a == .gaVerder else { return a }
        guard p >= 0, p <= q.grootte else { throw Fout("De Mac gaf een onbekend antwoord.") }
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }; try h.seek(toOffset: UInt64(p)); voortgang(Double(p) / Double(q.grootte))
        while p < q.grootte {
            guard let d = try h.read(upToCount: 256 << 10), !d.isEmpty else { throw Fout("De opname kon niet worden gelezen.") }
            try await l.stuur(d); p += Int64(d.count); voortgang(Double(p) / Double(q.grootte))
        }
        (a, _) = try await l.leesAntwoord(); return a
    }

    // MARK: Lezen

    public static func meld(_ openbaar: Data, naam: String, over l: Lijn) async throws -> Leesantwoord { try JSONDecoder().decode(Leesantwoord.self, from: try await vraag(.meld(openbaar: openbaar, naam: naam), l)) }
    public static func lijst(over l: Lijn) async throws -> Leeslijst? { let d = try await vraag(.lijst, l); return d.isEmpty ? nil : try JSONDecoder().decode(Leeslijst.self, from: d) }
    public static func stuk(_ naam: String, over l: Lijn) async throws -> Data? { let d = try await vraag(.stuk(naam), l); return d.isEmpty ? nil : d }
    private static func vraag(_ v: Leesvraag, _ l: Lijn) async throws -> Data { try await l.stuurVraag(v); return try await l.leesPak(hoogstens: 64 << 20) }

    public enum Zoekfout: Error { case nietGevonden, geenToestemming }
    /// Zoekt de eigen Mac op het netwerk.
    public static func zoek(_ geheim: Data, wacht: Double = 8) async throws -> NWEndpoint {
        let naam = Overdracht.naam(geheim), p = NWParameters.tcp; p.prohibitedInterfaceTypes = [.cellular]
        let b = NWBrowser(for: .bonjour(type: Overdracht.dienst, domain: nil), using: p), rij = DispatchQueue(label: "manollo.zoek"); defer { b.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<NWEndpoint, Error>) in
                rij.async {
                    var al = false, mag = true; func klaar(_ r: Result<NWEndpoint, Error>) { if !al { al = true; c.resume(with: r) } }
                    b.browseResultsChangedHandler = { r, _ in for x in r { if case .service(let n, _, _, _) = x.endpoint, n == naam { klaar(.success(x.endpoint)) } } }
                    b.stateUpdateHandler = { s in
                        switch s {
                        // -65570: iOS of macOS laat de app niet op het eigen netwerk. Kan nog veranderen zolang de vraag in beeld staat.
                        case .waiting(let f): if case .dns(let n) = f, n == -65570 { mag = false }
                        case .ready: mag = true
                        case .failed: klaar(.failure(Zoekfout.nietGevonden))
                        case .cancelled: klaar(.failure(CancellationError()))
                        default: break
                        }
                    }
                    b.start(queue: rij); rij.asyncAfter(deadline: .now() + wacht) { klaar(.failure(mag ? Zoekfout.nietGevonden : .geenToestemming)) }
                }
            }
        } onCancel: { b.cancel() }
    }
}
