import Foundation
import Inleveren
import Overdracht
import Teruglezen

/// Luistert op het eigen netwerk naar de gekoppelde iPhone en geeft elk versleuteld stuk door, heen en terug. Bewaart niets en begint zelf nooit een verbinding.
final class Dienst: NSObject, Ontvangdienst, Bak, @unchecked Sendable {
    weak var lijn: NSXPCConnection?
    private let slot = NSLock()
    private var nu: Luisteraar?, einde: ((String?) -> Void)?

    func luister(_ geheim: Data, gestopt: @escaping (String?) -> Void) {
        stop(nil)
        do {
            let l = try Luisteraar(geheim: geheim, bak: self)
            l.contact = { [weak self] in (self?.lijn?.remoteObjectProxyWithErrorHandler { _ in } as? Ontvangklant)?.contact() }
            l.vindbaar = { [weak self] j in (self?.lijn?.remoteObjectProxyWithErrorHandler { _ in } as? Ontvangklant)?.vindbaar(j) }
            l.gestopt = { [weak self] f in self?.stop(f) }
            slot.withLock { nu = l; einde = gestopt }
            Task { do { try await l.begin() } catch { self.stop(error.localizedDescription) } }
        } catch { gestopt(error.localizedDescription) }
    }
    func stop(_ f: String?) { let (l, e) = slot.withLock { () -> (Luisteraar?, ((String?) -> Void)?) in defer { nu = nil; einde = nil }; return (nu, einde) }; l?.stop(); e?(f) }

    private func vraag<T: Sendable>(_ anders: T, _ f: (Ontvangklant, @escaping (T) -> Void) -> Void) async -> T {
        await withCheckedContinuation { c in
            guard let k = lijn?.remoteObjectProxyWithErrorHandler({ _ in c.resume(returning: anders) }) as? Ontvangklant else { return c.resume(returning: anders) }
            f(k) { c.resume(returning: $0) }
        }
    }
    func begin(_ v: Inlevering.Vraag) async -> (Inlevering.Antwoord, Int64) {
        guard let d = try? JSONEncoder().encode(v) else { return (.beschadigd, 0) }
        return await vraag((.nietNu, 0)) { k, r in k.begin(d) { r((.init(rawValue: $0) ?? .nietNu, $1)) } }
    }
    func stuk(_ som: Data, _ vanaf: Int64, _ d: Data) async -> Bool { await vraag(false) { k, r in k.stuk(som, vanaf: vanaf, d) { r($0) } } }
    func einde(_ som: Data) async -> Inlevering.Antwoord { await vraag(.nietNu) { k, r in k.einde(som) { r(.init(rawValue: $0) ?? .nietNu) } } }
    func lees(_ v: Leesvraag) async -> Data? { guard let d = try? JSONEncoder().encode(v) else { return nil }; return await vraag(nil) { k, r in k.lees(d) { r($0) } } }
}
final class Deur: NSObject, NSXPCListenerDelegate {
    func listener(_ l: NSXPCListener, shouldAcceptNewConnection v: NSXPCConnection) -> Bool {
        let d = Dienst(); d.lijn = v
        v.exportedInterface = NSXPCInterface(with: Ontvangdienst.self); v.exportedObject = d; v.remoteObjectInterface = NSXPCInterface(with: Ontvangklant.self)
        v.invalidationHandler = { [weak d] in d?.stop(nil) }; v.interruptionHandler = v.invalidationHandler
        v.resume(); return true
    }
}
signal(SIGPIPE, SIG_IGN)
let deur = Deur(), ingang = NSXPCListener.service()
ingang.delegate = deur; ingang.resume()
