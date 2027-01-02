import Foundation
import GesprekkenKit
import Observation
import Teruglezen

/// Houdt het ontvangen van de iPhone aan de gang. De app zelf luistert niet op het netwerk; dat doet het onderdeel Ontvanger.
@MainActor @Observable final class Iphonelijn {
    /// Waarmee iPhone en Mac elkaar herkennen. Nieuw geheim is oude koppeling weg.
    private(set) var geheim: Data?
    private(set) var aan = UserDefaults.standard.object(forKey: "iphoneAan") as? Bool ?? true
    private(set) var storing: String?
    /// macOS laat de iPhone deze Mac nog niet vinden.
    private(set) var wachtOpToestemming = false
    @ObservationIgnored private var vindbaar = false
    /// Het laatste moment waarop een gekoppelde iPhone zich meldde.
    private(set) var contact = UserDefaults.standard.object(forKey: "iphoneContact") as? Date
    private(set) var laatste = UserDefaults.standard.object(forKey: "iphoneLaatste") as? Date
    /// De iPhone die je gesprekken mag lezen, en eentje die dat vraagt.
    private(set) var lezer: Leesbak.Lezer?
    private(set) var verzoek: Leesbak.Verzoek?
    @ObservationIgnored var bijVerzoek: @MainActor () -> Void = {}
    @ObservationIgnored private(set) lazy var lezen: Leesbak? = {
        guard let b = try? Plek.basis() else { return nil }; let l = Leesbak(map: b.appendingPathComponent(Self.eigen, isDirectory: true).appendingPathComponent("lezen", isDirectory: true))
        l.gevraagd = { [weak self] in Task { @MainActor in self?.kijkLezer(); self?.bijVerzoek() } }; return l
    }()
    func kijkLezer() { let l = lezen?.lezer, v = lezen?.verzoek; if l != lezer { lezer = l }; if v != verzoek { verzoek = v } }
    @ObservationIgnored private var lijn: NSXPCConnection?
    @ObservationIgnored private var klant: Klant?
    @ObservationIgnored private var opnieuw: Task<Void, Never>?
    @ObservationIgnored private var plek: @MainActor () -> Plek? = { nil }
    @ObservationIgnored private var binnen: @MainActor () -> Void = {}
    /// Een proefversie deelt de map met de echte app, maar nooit de koppeling.
    private static let eigen = "iphone-" + (Bundle.main.bundleIdentifier ?? "")
    private static var bestand: URL? { try? Plek.basis().appendingPathComponent(eigen + ".geheim") }

    func begin(plek: @escaping @MainActor () -> Plek?, binnen: @escaping @MainActor () -> Void) {
        self.plek = plek; self.binnen = binnen
        geheim = Self.bestand.flatMap { try? Data(contentsOf: $0) }.flatMap { $0.count == 32 ? $0 : nil }; kijkLezer(); zorg()
    }
    /// Zorgt dat er een geheim is om in de code te zetten.
    func koppel() throws {
        if geheim == nil {
            guard let u = Self.bestand else { throw Fout("De koppeling kan niet worden bewaard.") }
            let g = Koppelcode.nieuwGeheim()
            try g.write(to: u, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path); geheim = g
        }
        zet(true)
    }
    func ontkoppel(_ a: Archief?) { lezen?.vergeet(a); kijkLezer(); if let u = Self.bestand { try? FileManager.default.removeItem(at: u) }; geheim = nil; contact = nil; UserDefaults.standard.removeObject(forKey: "iphoneContact"); stop() }
    func zet(_ a: Bool) { aan = a; UserDefaults.standard.set(a, forKey: "iphoneAan"); if a { zorg() } else { stop() } }

    private func stop() { opnieuw?.cancel(); opnieuw = nil; storing = nil; wachtOpToestemming = false; let l = lijn; lijn = nil; l?.invalidate() }
    private func zorg() {
        guard aan, lijn == nil, let geheim, let basis = try? Plek.basis() else { return }
        let k = klant ?? Klant(bak: Inleverbak(map: basis.appendingPathComponent(Self.eigen, isDirectory: true), lezen: lezen) { [weak self] in await self?.plek() })
        k.zichtbaar = { [weak self] j in self?.vindbaar = j; if j { self?.wachtOpToestemming = false } }
        k.gemeld = { [weak self] in self?.meld() }; k.klaar = { [weak self] in self?.laatste = .now; UserDefaults.standard.set(Date.now, forKey: "iphoneLaatste"); self?.binnen() }; klant = k
        let l = NSXPCConnection(serviceName: (Bundle.main.bundleIdentifier ?? "") + ".ontvanger")
        l.remoteObjectInterface = NSXPCInterface(with: Ontvangdienst.self); l.exportedInterface = NSXPCInterface(with: Ontvangklant.self); l.exportedObject = k
        let weg: @Sendable (String?) -> Void = { [weak self, weak l] f in Task { @MainActor in guard let self, let l, self.lijn === l else { return }; self.viel(f) } }
        l.interruptionHandler = { weg(nil) }; l.invalidationHandler = { weg(nil) }
        l.resume(); lijn = l; vindbaar = false
        Task { [weak self, weak l] in try? await Task.sleep(for: .seconds(4)); if let self, let l, self.lijn === l, !self.vindbaar { self.wachtOpToestemming = true } }
        (l.remoteObjectProxyWithErrorHandler { _ in weg(nil) } as? Ontvangdienst)?.luister(geheim) { weg($0) }
    }
    /// Het luisteren viel weg, bijvoorbeeld na een ander netwerk of een lange slaap. Even wachten en opnieuw.
    private func viel(_ f: String?) {
        stop(); storing = f
        opnieuw = Task { [weak self] in try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { self?.opnieuw = nil; self?.zorg() } }
    }
    #if DEBUG
    func proef(gekoppeld: Bool) { try? koppel(); if gekoppeld { meld(); laatste = .now } else { contact = nil } }
    #endif
    private func meld() { contact = .now; storing = nil; UserDefaults.standard.set(Date.now, forKey: "iphoneContact") }

    private final class Klant: NSObject, Ontvangklant, @unchecked Sendable {
        let bak: Inleverbak
        @MainActor var gemeld: () -> Void = {}
        @MainActor var klaar: () -> Void = {}
        @MainActor var zichtbaar: (Bool) -> Void = { _ in }
        init(bak: Inleverbak) { self.bak = bak }
        func vindbaar(_ ja: Bool) { Task { @MainActor in self.zichtbaar(ja) } }
        func contact() { Task { @MainActor in self.gemeld() } }
        func begin(_ vraag: Data, antwoord: @escaping (UInt8, Int64) -> Void) {
            guard vraag.count < 8192, let v = try? JSONDecoder().decode(Inlevering.Vraag.self, from: vraag) else { return antwoord(Inlevering.Antwoord.beschadigd.rawValue, 0) }
            Task { let (a, n) = await bak.begin(v); antwoord(a.rawValue, n) }
        }
        func stuk(_ som: Data, vanaf: Int64, _ d: Data, antwoord: @escaping (Bool) -> Void) { Task { antwoord(await bak.stuk(som, vanaf, d)) } }
        func lees(_ vraag: Data, antwoord: @escaping (Data?) -> Void) {
            guard vraag.count < 8192, let v = try? JSONDecoder().decode(Leesvraag.self, from: vraag) else { return antwoord(nil) }
            Task { antwoord(await bak.lees(v)) }
        }
        func einde(_ som: Data, antwoord: @escaping (UInt8) -> Void) { Task { let a = await bak.einde(som); if a == .klaar { await MainActor.run { self.klaar() } }; antwoord(a.rawValue) } }
    }
}
