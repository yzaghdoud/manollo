import Foundation
import Inleveren
import Network
import Teruglezen

/// Waar het ontvangen heen gaat. De luisteraar zelf bewaart niets en beslist niets.
public protocol Bak: Sendable {
    func begin(_ v: Inlevering.Vraag) async -> (Inlevering.Antwoord, Int64)
    func stuk(_ som: Data, _ vanaf: Int64, _ d: Data) async -> Bool
    func einde(_ som: Data) async -> Inlevering.Antwoord
    func lees(_ v: Leesvraag) async -> Data?
}

/// De kant van de Mac.
public final class Luisteraar: @unchecked Sendable {
    private let l: NWListener, bak: any Bak, rij = DispatchQueue(label: "manollo.luisteraar")
    private var lijnen: [ObjectIdentifier: Lijn] = [:]
    /// Een gekoppelde iPhone heeft zich gemeld.
    public var contact: (@Sendable () -> Void)?
    /// Het luisteren is gestopt zonder dat daarom is gevraagd.
    public var gestopt: (@Sendable (String) -> Void)?
    /// Of de iPhone deze Mac kan vinden. Blijft uit zolang macOS daar nog geen toestemming voor heeft.
    public var vindbaar: (@Sendable (Bool) -> Void)?
    public var poort: UInt16 { l.port?.rawValue ?? 0 }

    public init(geheim: Data, bak: any Bak, adverteer: Bool = true) throws {
        self.bak = bak; l = try NWListener(using: Overdracht.parameters(geheim))
        if adverteer { l.service = .init(name: Overdracht.naam(geheim), type: Overdracht.dienst) }
    }
    @discardableResult public func begin() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            var al = false
            l.serviceRegistrationUpdateHandler = { [weak self] s in if case .add = s { self?.vindbaar?(true) } else { self?.vindbaar?(false) } }
            l.newConnectionHandler = { [weak self] v in self?.neem(v) }
            l.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready: if !al { al = true; c.resume() }
                case .failed(let f): if al { self?.gestopt?(f.localizedDescription) } else { al = true; c.resume(throwing: f) }
                case .cancelled: if !al { al = true; c.resume(throwing: CancellationError()) }
                default: break
                }
            }
            l.start(queue: rij)
        }
        return poort
    }
    public func stop() { l.cancel(); rij.async { self.lijnen.values.forEach { $0.sluit() }; self.lijnen = [:] } }

    private func neem(_ v: NWConnection) {
        // Meer dan een paar tegelijk is nooit een iPhone van jezelf.
        guard lijnen.count < 4 else { return v.cancel() }
        let x = Lijn(v), k = ObjectIdentifier(x); lijnen[k] = x
        Task { [weak self] in try? await self?.bedien(x); x.sluit(); self?.rij.async { self?.lijnen[k] = nil } }
    }
    private func bedien(_ x: Lijn) async throws {
        try await x.open(); contact?()
        while true {
            let q: Inlevering.Vraag
            switch try await x.leesVraag() {
            case .lezen(let v): try await x.stuurPak(await bak.lees(v) ?? Data()); continue
            case .inleveren(let v): q = v
            }
            var (a, p) = await bak.begin(q); try await x.antwoord(a, p)
            guard a == .gaVerder else { continue }
            while p < q.grootte {
                let nog = Int(min(q.grootte - p, 1 << 20)), d = try await x.lees(minstens: min(nog, 128 << 10), hoogstens: nog)
                guard await bak.stuk(q.som, p, d) else { return }; p += Int64(d.count)
            }
            a = await bak.einde(q.som); try await x.antwoord(a, 0)
        }
    }
}
