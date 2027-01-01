import AppKit
import GesprekkenKit

/// Een fout van het ophaalonderdeel, met wat de app ermee moet.
struct Bronfout: LocalizedError { let tekst: String, soort: Ophaalfout; var errorDescription: String? { tekst } }

/// De lijn naar het ophaalonderdeel. De app zelf heeft geen internet; alles van buiten komt hierlangs binnen.
@MainActor final class Ophaallijn {
    private var lijn: NSXPCConnection?
    private let klant = Klant()
    /// Nieuw aanmeldbewijs, om meteen te bewaren.
    var vernieuwd: (String, Data) -> Void = { _, _ in }
    var voortgang: (Double) -> Void = { _ in }
    init() {
        klant.nieuw = { [weak self] b, d in self?.vernieuwd(b, d) }
        klant.deel = { [weak self] v in self?.voortgang(v) }
    }
    private func dienst(_ mis: @escaping @Sendable (Error) -> Void) -> Ophaaldienst? {
        if lijn == nil {
            let l = NSXPCConnection(serviceName: (Bundle.main.bundleIdentifier ?? "") + ".ophaler")
            l.remoteObjectInterface = NSXPCInterface(with: Ophaaldienst.self); l.exportedInterface = NSXPCInterface(with: Ophaalklant.self); l.exportedObject = klant
            l.invalidationHandler = { [weak self] in Task { @MainActor in self?.lijn = nil } }
            l.resume(); lijn = l
        }
        return lijn?.remoteObjectProxyWithErrorHandler(mis) as? Ophaaldienst
    }
    private func vraag<T: Sendable>(_ f: (Ophaaldienst, @escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
                let een = Eenmaal(c)
                guard let d = dienst({ _ in een.klaar(.failure(Bronfout(tekst: "Het ophalen viel weg. Probeer het opnieuw.", soort: .anders))) }) else { return een.klaar(.failure(Bronfout(tekst: "Het ophaalonderdeel start niet.", soort: .anders))) }
                f(d) { een.klaar($0) }
            }
        } onCancel: { Task { @MainActor in self.dienst { _ in }?.stop() } }
    }
    private nonisolated static func fout(_ t: String?, _ s: Int) -> Error { let s = Ophaalfout(rawValue: s) ?? .anders; return s == .gestopt ? CancellationError() : Bronfout(tekst: t ?? "Onbekende fout.", soort: s) }

    func verbind(_ bron: String) async throws -> Data {
        try await vraag { d, k in d.verbind(bron) { b, f in k(b.map { .success($0) } ?? .failure(f == "Gestopt." ? CancellationError() : Bronfout(tekst: f ?? "Onbekende fout.", soort: .anders))) } }
    }
    func roep(_ bron: String, _ bewijs: Data, _ opdracht: String, _ waarden: [String: Any]) async throws -> [String] {
        let w = try JSONSerialization.data(withJSONObject: waarden)
        let d: Data = try await vraag { d, k in d.roep(bron, bewijs: bewijs, opdracht: opdracht, waarden: w) { b, f, s in k(b.map { .success($0) } ?? .failure(Self.fout(f, s))) } }
        return try JSONDecoder().decode([String].self, from: d)
    }
    /// Elk stuk wordt versleuteld zodra het binnenkomt; er staat nooit een leesbaar bestand op schijf.
    func audio(_ bron: String, _ adres: String, doel: URL) async throws -> AudioSchrijver {
        let pijp = Pipe(), uit = pijp.fileHandleForReading
        let lezer = Task.detached(priority: .userInitiated) { () throws -> AudioSchrijver in
            let s = try AudioSchrijver(doel)
            while let d = try uit.read(upToCount: 1 << 18), !d.isEmpty { try s.voegToe(d) }
            try s.sluit(); return s
        }
        do {
            let n: Int64 = try await vraag { d, k in d.audio(bron, adres: adres, naar: pijp.fileHandleForWriting) { n, f, s in k(f == nil ? .success(n) : .failure(Self.fout(f, s))) }; try? pijp.fileHandleForWriting.close() }
            let s = try await lezer.value
            guard Int64(s.lengte) == n, n > 0 else { throw Bronfout(tekst: "De audio kwam niet volledig binnen.", soort: .anders) }
            return s
        } catch { try? pijp.fileHandleForWriting.close(); _ = try? await lezer.value; try? FileManager.default.removeItem(at: doel); throw error }
    }
    func stop() { if lijn != nil { dienst { _ in }?.stop() } }

    private final class Eenmaal<T: Sendable>: @unchecked Sendable {
        private let slot = NSLock(); private var c: CheckedContinuation<T, Error>?
        init(_ c: CheckedContinuation<T, Error>) { self.c = c }
        func klaar(_ r: Result<T, Error>) { let x = slot.withLock { let x = c; c = nil; return x }; x?.resume(with: r) }
    }
    private final class Klant: NSObject, Ophaalklant, @unchecked Sendable {
        var nieuw: @MainActor (String, Data) -> Void = { _, _ in }, deel: @MainActor (Double) -> Void = { _ in }
        func open(_ adres: URL) { guard adres.scheme == "https" else { return }; Task { @MainActor in NSWorkspace.shared.open(adres) } }
        func vernieuwd(_ bron: String, bewijs: Data, gezien: @escaping () -> Void) { Task { @MainActor in self.nieuw(bron, bewijs); gezien() } }
        func voortgang(_ d: Double) { Task { @MainActor in self.deel(d) } }
    }
}
