import BackgroundTasks
import Inleveren
import Network
import Observation
import Overdracht
import UIKit

/// Brengt opnames vanzelf naar de Mac: na het stoppen, bij het openen van de app en af en toe op de achtergrond.
@MainActor @Observable final class Verzender {
    enum Stand: Equatable { case rust, zoekt, bezig(Double), nietGevonden, geenToestemming, opnieuwKoppelen, andereKluis, vol, mislukt }
    private(set) var stand: Stand = .rust
    /// Of de Mac bij de laatste poging antwoordde.
    private(set) var gezien: Date?
    @ObservationIgnored private let voorraad: Voorraad
    @ObservationIgnored private let lezen: Lezen
    @ObservationIgnored private var werk: Task<Void, Never>?
    @ObservationIgnored private var voor = false
    @ObservationIgnored private var slaap: Task<Void, Never>?
    private static let kijk = "nl.voorbeeld.manollo.kijk", over = "nl.voorbeeld.manollo.overzetten"

    init(_ v: Voorraad, _ l: Lezen) {
        voorraad = v; lezen = l
        for n in [Self.kijk, Self.over] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: n, using: .main) { [weak self] t in MainActor.assumeIsolated { self?.achtergrond(t) } }
        }
    }

    // MARK: Wanneer

    func opVoorgrond() { voor = true; voorraad.ruimOudOp(); ga() }
    func opAchtergrond() { voor = false; plan() }
    /// Begint als er iets te doen is. `proef` zoekt ook zonder opnames, zodat iOS de vraag om toestemming meteen na het koppelen stelt.
    func ga(proef: Bool = false) {
        // Hij wacht tussen twee rondes: dan nu meteen de volgende.
        if werk != nil { slaap?.cancel(); return }
        guard werk == nil, voorraad.mac != nil, proef || doen else { if voorraad.wachtend.isEmpty, werk == nil { stand = .rust }; return }
        // Zo mag een overdracht nog even doorlopen als je de app net dicht doet.
        var bon = UIBackgroundTaskIdentifier.invalid
        func klaar() { if bon != .invalid { UIApplication.shared.endBackgroundTask(bon); bon = .invalid } }
        bon = UIApplication.shared.beginBackgroundTask(withName: "overzetten") { [weak self] in MainActor.assumeIsolated { self?.werk?.cancel(); klaar() } }
        werk = Task {
            var eerste = proef
            while !Task.isCancelled, eerste || doen {
                eerste = false; await ronde()
                // Zolang de app open is blijft hij rustig proberen.
                guard voor, doen, stand != .opnieuwKoppelen, stand != .andereKluis else { break }
                let n = lezen.wacht ? 3.0 : voorraad.wachtend.isEmpty ? 30 : 15, t = Task { _ = try? await Task.sleep(for: .seconds(n)) }
                slaap = t; await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }; slaap = nil
            }
            werk = nil; if voorraad.wachtend.isEmpty, stand != .geenToestemming { stand = .rust }
            if !voor { plan() }; klaar()
        }
    }
    /// Opnames om te sturen, of gesprekken om bij te houden.
    private var doen: Bool { !voorraad.wachtend.isEmpty || lezen.aan }
    func opnieuw() { werk?.cancel(); Task { await werk?.value; ga() } }

    private func plan() {
        guard doen, voorraad.mac?.geheim != nil else { return }
        let a = BGAppRefreshTaskRequest(identifier: Self.kijk); a.earliestBeginDate = .init(timeIntervalSinceNow: 15 * 60)
        let b = BGProcessingTaskRequest(identifier: Self.over); b.requiresNetworkConnectivity = true; b.earliestBeginDate = .init(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(a); try? BGTaskScheduler.shared.submit(b)
    }
    private func achtergrond(_ t: BGTask) {
        plan(); ga(); let w = werk
        t.expirationHandler = { MainActor.assumeIsolated { w?.cancel() } }
        Task { await w?.value; t.setTaskCompleted(success: voorraad.wachtend.isEmpty) }
    }

    // MARK: Overzetten

    /// Eén poging: de Mac zoeken en alles sturen wat klaarstaat.
    private func ronde() async {
        guard let mac = voorraad.mac else { return }
        guard let geheim = mac.geheim else { stand = .opnieuwKoppelen; return }
        if stand != .nietGevonden { stand = .zoekt }
        var l: Lijn?; defer { l?.sluit() }
        do {
            #if DEBUG
            let adres = UserDefaults.standard.integer(forKey: "poort")
            let x = Lijn(adres > 0 ? .hostPort(host: "127.0.0.1", port: .init(rawValue: UInt16(adres))!) : try await Zender.zoek(geheim), geheim: geheim); l = x
            #else
            let x = Lijn(try await Zender.zoek(geheim), geheim: geheim); l = x
            #endif
            try await x.open(); gezien = .now
            var mis: Stand?
            for s in voorraad.wachtend {
                try Task.checkCancellation(); stand = .bezig(0)
                let u = try await Task.detached { try Voorraad.pakIn([s]) }.value; defer { try? FileManager.default.removeItem(at: u[0].deletingLastPathComponent()) }
                let a = try await Zender.stuur(u[0], over: x) { d in Task { @MainActor in if case .bezig = self.stand { self.stand = .bezig(d) } } }
                switch a {
                case .klaar: voorraad.bevestig(s.id)
                case .andereKluis: mis = .andereKluis
                case .vol: mis = .vol
                case .nietNu: mis = .nietGevonden
                case .beschadigd, .gaVerder: mis = .mislukt
                }
            }
            if lezen.aan { try await lezen.haalOp(x) }
            stand = mis ?? .rust
        } catch Zender.Zoekfout.geenToestemming { stand = .geenToestemming }
        catch { stand = .nietGevonden }
    }
}
