import SwiftUI
import GesprekkenKit
import Spraak

extension Spraakmodel {
    static let map = Bundle.main.resourceURL!.appendingPathComponent("Modellen")
    /// Wat er in de app zit.
    static let aanwezig = alle.filter { FileManager.default.fileExists(atPath: map.appendingPathComponent($0.bestand).path) }
    static func naam(_ id: String) -> String { id == Uitschrift.krisp ? "Krisp" : alle.first { $0.id == id }?.naam ?? id }
}

/// Schrijft gesprekken een voor een uit, op de achtergrond. De audio blijft in het geheugen en gaat nergens heen.
@MainActor @Observable final class Schrijver {
    struct Taak: Hashable, Sendable { let gesprek: String, model: Spraakmodel }
    private(set) var nu: Taak?
    private(set) var deel = 0.0
    private(set) var wacht: [Taak] = []
    /// Gaat omhoog als er een versie bij is.
    private(set) var klaar = 0
    private var loop: Task<Void, Never>?
    private var rem = Rem()
    private var straks: (() -> Void)?
    var bezig: Bool { nu != nil }
    var loopt: Bool { loop != nil }

    /// Laat het model halverwege stoppen, van buiten zijn eigen draad.
    final class Rem: @unchecked Sendable {
        private let slot = NSLock(); private var uit = false, doe: (() -> Void)?
        var gestopt: Bool { slot.withLock { uit } }
        func zet(_ f: (() -> Void)?) { let nu = slot.withLock { doe = f; return uit }; if nu { f?() } }
        func trek() { let f = slot.withLock { uit = true; return doe }; f?() }
    }

    func begin(_ a: Archief, _ taken: [Taak], af: @escaping @MainActor (Taak, String?) -> Void) {
        for t in taken where t != nu && !wacht.contains(t) { wacht.append(t) }
        // Nog aan het stoppen? Dan begint het nieuwe werk zodra de motor vrij is.
        if loop != nil, rem.gestopt { straks = { [weak self] in self?.begin(a, [], af: af) } }
        guard loop == nil, !wacht.isEmpty else { return }
        rem = Rem(); nu = wacht.first
        let r = rem
        loop = Task.detached(priority: .userInitiated) { [weak self] in
            let wakker = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Gesprek uitschrijven")
            var vorig: (id: String, geluid: [Float], beurten: [Beurt])?, model: (Spraakmodel, Uitschrijver)?
            while let t = await self?.volgende(r) {
                var f: String?
                do {
                    if vorig?.id != t.gesprek {
                        vorig = nil
                        guard let au = try a.audio(t.gesprek) else { throw Fout("Bij dit gesprek is geen audio.") }
                        let g = try Geluid(au.lezer, uti: au.uti), m = try g.alles(stop: { r.gestopt })
                        let s = try Sprekerscheider(Spraakmodel.map.appendingPathComponent(Spraakmodel.sprekers))
                        r.zet { s.annuleer() }; defer { r.zet(nil) }
                        vorig = (t.gesprek, m, try s.beurten(m))
                    }
                    if r.gestopt { break }
                    if model?.0 != t.model { model = nil; model = (t.model, try Uitschrijver(Spraakmodel.map.appendingPathComponent(t.model.bestand))) }
                    let u = model!.1; r.zet { u.annuleer() }; defer { r.zet(nil) }
                    let begin = Date()
                    let w = try u.woorden(vorig!.geluid, beurten: vorig!.beurten) { d in Task { @MainActor in self?.verder(t, d) } }
                    if r.gestopt { break }
                    guard !w.isEmpty else { throw Fout("Er is geen spraak gevonden.") }
                    try a.bewaar(t.gesprek, model: t.model.id, rekentijd: Date().timeIntervalSince(begin), Knippen.stukken(w, vorig!.beurten).map { .init(start: $0.start, eind: $0.eind, spreker: $0.spreker, tekst: $0.tekst, tijden: $0.tijden) })
                } catch { if r.gestopt { break }; f = error.localizedDescription }
                let g = f; await MainActor.run { self?.klaar += 1; af(t, g) }
            }
            // Eerst de modellen vrijgeven, dan pas melden dat het klaar is.
            model = nil; vorig = nil
            ProcessInfo.processInfo.endActivity(wakker)
            await self?.gedaan()
        }
    }
    private func volgende(_ r: Rem) -> Taak? { nu = nil; deel = 0; guard !r.gestopt, !wacht.isEmpty else { return nil }; nu = wacht.removeFirst(); return nu }
    private func verder(_ t: Taak, _ d: Double) { if t == nu { deel = d } }
    private func gedaan() { loop = nil; nu = nil; deel = 0; let f = straks; straks = nil; f?() }
    func stop() { wacht = []; nu = nil; straks = nil; rem.trek() }
    func stopEnWacht() async { stop(); await loop?.value }
}

extension Geluid {
    /// Het hele gesprek, in stukken gelezen zodat stoppen snel gaat.
    func alles(stop: () -> Bool) throws -> [Float] {
        var uit: [Float] = [], t = 0.0
        while !stop() { let d = try lees(vanaf: t, duur: 60); uit += d; if d.count < Int(59 * Self.maat) { break }; t += 60 }
        return uit
    }
}

/// Wat er staat zolang er geen transcript is: het komt vanzelf, of er is één knop.
struct TranscriptKomt: View {
    @Environment(Model.self) private var m
    @Environment(Schrijver.self) private var s
    let g: Gesprek
    var body: some View {
        VStack(spacing: 14) {
            if s.nu?.gesprek == g.id {
                Text("Het transcript wordt gemaakt").font(.title3.weight(.semibold))
                ProgressView(value: s.deel).frame(width: 240)
                Text("Dit gebeurt op je Mac. Je kunt gewoon verder werken.").foregroundStyle(.secondary)
            } else if s.wacht.contains(where: { $0.gesprek == g.id }) {
                Text("Het transcript komt zo").font(.title3.weight(.semibold))
                Text("Eerst wordt een ander gesprek afgemaakt.").foregroundStyle(.secondary)
            } else if let f = m.geenTranscript[g.id] {
                Text("Geen transcript").font(.title3.weight(.semibold))
                Text(f).foregroundStyle(.secondary)
                Button("Probeer opnieuw") { m.maakTranscript(g.id) }
            } else if g.heeftAudio, !Spraakmodel.aanwezig.isEmpty {
                Text("Nog geen transcript").font(.title3.weight(.semibold))
                Button("Maak transcript") { m.maakTranscript(g.id) }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Text("Geen transcript").font(.title3.weight(.semibold))
                Text("Bij dit gesprek is geen audio, dus er kan geen tekst van worden gemaakt.").foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 90).animation(Veer.vlot, value: s.nu)
    }
}
