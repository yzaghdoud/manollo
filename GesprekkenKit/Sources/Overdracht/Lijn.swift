import CryptoKit
import Foundation
import Inleveren
import Network
import Teruglezen

/// Hoe iPhone en Mac elkaar op het eigen netwerk vinden en vertrouwen. Beide kennen het geheim uit de QR-code; zonder dat komt er geen verbinding.
public enum Overdracht {
    public static let dienst = "_manollo._tcp"
    private static func afgeleid(_ g: Data, _ doel: String, _ n: Int) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: g), info: Data("manollo/\(doel)/1".utf8), outputByteCount: n) }
    /// Hieraan herkent de iPhone zijn Mac. Voor anderen is het een betekenisloze reeks.
    public static func naam(_ geheim: Data) -> String { afgeleid(geheim, "naam", 10).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } }

    static func parameters(_ geheim: Data) -> NWParameters {
        let t = NWProtocolTLS.Options(), o = t.securityProtocolOptions
        let k = afgeleid(geheim, "lijn", 32).withUnsafeBytes { DispatchData(bytes: $0) }, n = Data("manollo".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(o, k as __DispatchData, n as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(o, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_256_GCM_SHA384))!)
        sec_protocol_options_set_min_tls_protocol_version(o, .TLSv12); sec_protocol_options_set_max_tls_protocol_version(o, .TLSv12)
        let c = NWProtocolTCP.Options(); c.enableKeepalive = true; c.keepaliveIdle = 10; c.connectionTimeout = 10
        let p = NWParameters(tls: t, tcp: c)
        // Alleen het eigen netwerk, nooit via 4G of 5G.
        p.prohibitedInterfaceTypes = [.cellular]; return p
    }
}

/// Eén verbinding. Blijft het te lang stil, dan gaat hij dicht.
public final class Lijn: @unchecked Sendable {
    private let v: NWConnection, rij = DispatchQueue(label: "manollo.lijn")
    private var wekker: DispatchWorkItem?
    public init(_ e: NWEndpoint, geheim: Data) { v = NWConnection(to: e, using: Overdracht.parameters(geheim)) }
    init(_ v: NWConnection) { self.v = v }
    public func sluit() { v.cancel() }

    private func doe<T>(_ wacht: Double, _ f: @escaping (CheckedContinuation<T, Error>) -> Void) async throws -> T {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let w = DispatchWorkItem { [v] in v.cancel() }; rij.asyncAfter(deadline: .now() + wacht, execute: w); defer { w.cancel() }
            return try await withCheckedThrowingContinuation { c in rij.async { f(c) } }
        } onCancel: { v.cancel() }
    }
    public func open(wacht: Double = 12) async throws {
        try await doe(wacht) { [v, rij] (c: CheckedContinuation<Void, Error>) in
            var al = false; func klaar(_ r: Result<Void, Error>) { if !al { al = true; c.resume(with: r) } }
            if v.state == .cancelled { return klaar(.failure(CancellationError())) }
            v.stateUpdateHandler = { s in
                switch s {
                case .ready: klaar(.success(()))
                case .failed(let f): klaar(.failure(f)); self.v.cancel()
                case .waiting(.tls(let f)): klaar(.failure(NWError.tls(f))); self.v.cancel()
                case .cancelled: klaar(.failure(CancellationError()))
                default: break
                }
            }
            v.start(queue: rij)
        }
    }
    func stuur(_ d: Data) async throws { try await doe(40) { [v] (c: CheckedContinuation<Void, Error>) in v.send(content: d, completion: .contentProcessed { f in if let f { c.resume(throwing: f) } else { c.resume() } }) } }
    func lees(minstens: Int, hoogstens: Int, wacht: Double = 40) async throws -> Data {
        try await doe(wacht) { [v] (c: CheckedContinuation<Data, Error>) in
            v.receive(minimumIncompleteLength: minstens, maximumLength: hoogstens) { d, _, _, f in
                if let d, d.count >= minstens { c.resume(returning: d) } else { c.resume(throwing: f ?? .posix(.ECONNRESET)) }
            }
        }
    }
    func lees(_ n: Int, wacht: Double = 40) async throws -> Data { try await lees(minstens: n, hoogstens: n, wacht: wacht) }

    // Antwoord van de Mac: één byte en een getal.
    func antwoord(_ a: Inlevering.Antwoord, _ n: Int64) async throws { var d = Data([a.rawValue]); withUnsafeBytes(of: n.littleEndian) { d.append(contentsOf: $0) }; try await stuur(d) }
    func leesAntwoord() async throws -> (Inlevering.Antwoord, Int64) {
        // Het controleren van een lange opname duurt even.
        let d = [UInt8](try await lees(9, wacht: 120)); guard let a = Inlevering.Antwoord(rawValue: d[0]) else { throw Fout("De Mac gaf een onbekend antwoord.") }
        return (a, d[1...].reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) })
    }
    enum Vraag { case inleveren(Inlevering.Vraag), lezen(Leesvraag) }
    func stuurVraag(_ q: some Encodable) async throws { try await stuurPak(JSONEncoder().encode(q)) }
    func leesVraag() async throws -> Vraag {
        let d = try await leesPak(hoogstens: 4096, wacht: 90)
        if let q = try? JSONDecoder().decode(Inlevering.Vraag.self, from: d) { return .inleveren(q) }
        return .lezen(try JSONDecoder().decode(Leesvraag.self, from: d))
    }
    // Een pak: de lengte en dan de inhoud. Leeg betekent: dat is er niet.
    func stuurPak(_ j: Data) async throws { var d = Data(); withUnsafeBytes(of: UInt32(j.count).littleEndian) { d.append(contentsOf: $0) }; try await stuur(d + j) }
    func leesPak(hoogstens: Int, wacht: Double = 40) async throws -> Data {
        let n = [UInt8](try await lees(4, wacht: wacht)).reversed().reduce(0) { $0 << 8 | Int($1) }; guard n <= hoogstens else { throw Fout("onbekend") }
        var d = Data(); while d.count < n { d += try await lees(minstens: min(n - d.count, 64 << 10), hoogstens: min(n - d.count, 1 << 20)) }
        return d
    }
}
