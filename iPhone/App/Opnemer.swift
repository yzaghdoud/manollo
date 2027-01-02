import AVFoundation
import CallKit
import Inleveren
import Observation
import UIKit
import UserNotifications

/// Neemt op met de microfoon van de iPhone, ook met het scherm uit. Alles gaat meteen versleuteld naar de opslag.
@MainActor @Observable final class Opnemer {
    enum Pauze: Equatable { case zelf, telefoontje, anders }
    private(set) var stuk: Stuk?
    private(set) var duur = 0.0
    /// Hoe hard het nu klinkt, van 0 tot 1.
    private(set) var luid = 0.0
    private(set) var pauze: Pauze?
    /// Tot wanneer alles is bewaard.
    private(set) var tot = Date.now
    private(set) var let_op: String?
    var fout: String?
    var geenMicrofoon = false
    var loopt: Bool { stuk != nil }

    private let voorraad: Voorraad
    @ObservationIgnored private var band: Band?
    @ObservationIgnored private var vang: Vang?
    @ObservationIgnored private var pakket: Pakket?
    @ObservationIgnored private var klok: Task<Void, Never>?
    @ObservationIgnored private var bewaard = 0.0
    @ObservationIgnored private var bewaardeTitel = ""
    @ObservationIgnored private var mis = 0
    @ObservationIgnored private var begonnen = Date.now
    @ObservationIgnored private let bellen = CXCallObserver()
    private static let melding = "pauze", zonderNaam = "Gesprek aan tafel"

    init(_ v: Voorraad) {
        voorraad = v; UIDevice.current.isBatteryMonitoringEnabled = true
        let n = NotificationCenter.default
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] m in
            let soort = (m.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init), o = AVAudioSession.InterruptionOptions(rawValue: m.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.onderbroken(soort == .began, verder: o.contains(.shouldResume)) }
        }
        // Een andere microfoon of een herstart van het geluid: opnieuw verbinden. Vlak na een start niet, dan kan het de start zelf zijn; blijft het stil, dan merkt `kijk` dat.
        for x in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.mediaServicesWereResetNotification] {
            n.addObserver(forName: x, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { guard let self, self.loopt, self.pauze == nil, -self.begonnen.timeIntervalSinceNow > 1 else { return }; self.verbind() } }
        }
    }

    // MARK: Begin en einde

    func begin() async {
        guard !loopt, let mac = voorraad.mac else { return }
        fout = nil; let_op = nil
        guard Self.vrij() > 200_000_000 else { fout = "Je iPhone is bijna vol. Maak eerst ruimte vrij."; return }
        #if DEBUG
        let mag = Proef.geluid != nil ? true : await AVAudioApplication.requestRecordPermission()
        #else
        let mag = await AVAudioApplication.requestRecordPermission()
        #endif
        guard mag else { geenMicrofoon = true; return }
        guard !loopt else { return }
        let id = "opname-" + UUID().uuidString.lowercased(), nu = Date.now
        do {
            let f = try Opnamebestand(Voorraad.plek(id, "gspa"))
            var p = Pakket(bronId: id, titel: Self.zonderNaam, start: nu, duur: 0)
            p.bron = "opname"; p.audio = .init(bestand: id + ".gspa", sleutel: f.sleutel, lengte: 0, uti: AudioSoort.opname)
            let s = Stuk(id: id, titel: "", start: nu, sleutel: mac.sleutel)
            try Zegel.maak(p, openbaar: mac.sleutel).write(to: Voorraad.plek(id, "lopend"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try Voorraad.schrijf(s)
            band = Band(f); pakket = p; duur = 0; luid = 0; pauze = nil; bewaard = 0; bewaardeTitel = ""; mis = 0
            try start()
            stuk = s; tik()
        } catch {
            band = nil; pakket = nil; vang?.stop(); vang = nil; voorraad.wis([id])
            fout = "De opname kon niet beginnen. \(error.localizedDescription)"
        }
    }

    func noem(_ t: String) { stuk?.titel = t }

    func stop() {
        guard var s = stuk, let b = band, var p = pakket else { return }
        klok?.cancel(); klok = nil; vang?.stop(); vang = nil; band = nil; pakket = nil; stuk = nil; pauze = nil
        meldNiet()
        defer { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        do {
            let r = try b.sluit()
            guard r.duur >= 1 else { voorraad.wis([s.id]); fout = "Er kwam geen geluid binnen, dus er is niets bewaard."; return }
            let t = Self.net(s.titel); s.titel = t; s.duur = r.duur; s.klaar = true
            p.titel = t; p.duur = r.duur; p.einde = .now; p.audio?.lengte = r.lengte
            try Zegel.maak(p, openbaar: s.sleutel).write(to: Voorraad.plek(s.id, "gsp"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            voorraad.zet(s); try? FileManager.default.removeItem(at: Voorraad.plek(s.id, "lopend"))
        } catch {
            // Wat er staat blijft staan; de Mac haalt het eruit.
            s.titel = Self.net(s.titel); s.duur = duur; voorraad.zet(s); fout = "De opname is niet netjes afgesloten. Zet hem gewoon over: je Mac haalt eruit wat er staat."
        }
        // Pas nu vragen: voor je eerste opname wil je geen vragen.
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
    }
    private static func net(_ t: String) -> String { let t = t.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? zonderNaam : t }

    // MARK: Pauze

    func zetPauze() { guard loopt, pauze == nil else { return }; pauzeer(.zelf) }
    private func pauzeer(_ w: Pauze) {
        vang?.stop(); vang = nil; luid = 0; tot = .now; pauze = w; leg()
    }
    func verder() {
        guard loopt, pauze != nil else { return }
        do { try start(); pauze = nil; mis = 0; fout = nil; meldNiet() }
        catch { fout = Self.belt(bellen) ? "Je bent nog aan het bellen. Hang eerst op." : "De microfoon is nu niet vrij. Probeer het zo nog eens." }
    }
    private static func belt(_ c: CXCallObserver) -> Bool { c.calls.contains { !$0.hasEnded } }
    private func onderbroken(_ begin: Bool, verder mag: Bool) {
        guard loopt else { return }
        if begin {
            guard pauze == nil else { return }
            pauzeer(Self.belt(bellen) ? .telefoontje : .anders); meld()
        } else if pauze == .anders, mag {
            // Na Siri of een wekker gaat het vanzelf verder. Na een telefoontje kies je dat zelf.
            if Self.belt(bellen) { pauze = .telefoontje } else if (try? start()) != nil { pauze = nil; mis = 0; meldNiet() }
        }
    }
    private func meld() {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent(); c.title = "Manollo staat op pauze"; c.body = "Tik om verder te gaan."
        UNUserNotificationCenter.current().add(.init(identifier: Self.melding, content: c, trigger: nil))
    }
    private func meldNiet() { let u = UNUserNotificationCenter.current(); u.removeDeliveredNotifications(withIdentifiers: [Self.melding]); u.removePendingNotificationRequests(withIdentifiers: [Self.melding]) }

    // MARK: Geluid

    private func start() throws {
        guard let band else { return }
        vang?.stop(); vang = nil; begonnen = .now; band.vers()
        #if DEBUG
        if let g = Proef.geluid { vang = Vang(proef: g, naar: band); return }
        #endif
        let s = AVAudioSession.sharedInstance()
        // Zonder bluetooth: op tafel hoort de iPhone zelf te luisteren, niet je oortjes.
        try s.setCategory(.record, mode: .default, options: [])
        // Een rinkelende telefoon onderbreekt niets; pas als je opneemt.
        try? s.setPrefersNoInterruptionsFromSystemAlerts(true)
        try s.setActive(true)
        if let i = s.availableInputs?.first(where: { $0.portType == .builtInMic }) { try? s.setPreferredInput(i) }
        vang = try Vang(naar: band)
    }
    private func verbind() { do { try start() } catch { mis += 1; if mis > 3 { pauzeer(.anders); meld(); fout = "De microfoon viel weg. Alles tot nu is bewaard." } } }

    private func tik() {
        klok?.cancel()
        klok = Task { [weak self] in
            while !Task.isCancelled { self?.kijk(); try? await Task.sleep(for: .milliseconds(250)) }
        }
    }
    private func kijk() {
        guard let b = band, loopt else { return }
        let r = b.stand(); if abs(r.duur - duur) > 0.01 { duur = r.duur }; if pauze == nil { luid = r.luid }
        if let f = r.fout { fout = "De opname is gestopt. \(f)"; stop(); return }
        if pauze == nil, r.stil > 3, -begonnen.timeIntervalSinceNow > 3 { verbind() } else if r.stil < 1 { mis = 0 }
        if duur - bewaard > 10 || (stuk?.titel ?? "") != bewaardeTitel && Int(duur) % 2 == 0 { leg() }
    }
    /// Legt tussendoor vast hoe ver de opname is en hoe hij heet, voor als de iPhone uitvalt.
    private func leg() {
        guard var s = stuk, var p = pakket else { return }
        if s.titel != bewaardeTitel { p.titel = Self.net(s.titel); try? Zegel.maak(p, openbaar: s.sleutel).write(to: Voorraad.plek(s.id, "lopend"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); bewaardeTitel = s.titel }
        bewaard = duur; s.duur = duur; s.titel = Self.net(s.titel); try? Voorraad.schrijf(s)
        let r = Self.vrij(), accu = UIDevice.current.batteryLevel, los = UIDevice.current.batteryState == .unplugged
        let_op = r < 400_000_000 ? "Je iPhone is bijna vol" : los && accu >= 0 && accu <= 0.1 ? "Je batterij is bijna leeg" : nil
        if r < 60_000_000 { fout = "Je iPhone is vol. De opname is gestopt en bewaard."; stop() }
    }
    private static func vrij() -> Int64 { (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max }
}

/// De lopende opname zelf, op de draad van het geluid.
final class Band: @unchecked Sendable {
    private let slot = NSLock(), f: Opnamebestand
    private var top: Float = 0, fout: String?, laatste = Date.now, klaar = false
    init(_ f: Opnamebestand) { self.f = f }
    func vers() { slot.withLock { laatste = .now } }
    func neem(_ x: [Float], hz: Double) {
        slot.withLock {
            guard !klaar else { return }
            laatste = .now; top = max(top, x.reduce(0) { max($0, abs($1)) })
            // Eén microfoon: aan beide kanten even hard.
            let y = x.map { $0 * 0.75 }
            do { try f.voegToe(mic: y, anderen: y, hz: hz) } catch { fout = error.localizedDescription }
        }
    }
    func stand() -> (duur: Double, luid: Double, stil: Double, fout: String?) {
        slot.withLock { defer { top = 0 }; return (f.duur, top <= 0 ? 0 : max(0, min(1, (20 * log10(Double(top)) + 50) / 50)), -laatste.timeIntervalSinceNow, fout) }
    }
    func sluit() throws -> (duur: Double, lengte: Int) { try slot.withLock { klaar = true; try f.sluit(); return (f.duur, f.lengte) } }
}

/// De verbinding met de microfoon.
final class Vang: @unchecked Sendable {
    private let motor = AVAudioEngine()
    private var proef: Task<Void, Never>?
    init(naar b: Band) throws {
        let i = motor.inputNode, f = i.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw Fout("De microfoon is nu niet vrij.") }
        i.installTap(onBus: 0, bufferSize: 4096, format: f) { buf, _ in
            guard let k = buf.floatChannelData else { return }
            let n = Int(buf.frameLength); b.neem(Array(UnsafeBufferPointer(start: k[0], count: n)), hz: buf.format.sampleRate)
        }
        motor.prepare()
        do { try motor.start() } catch { i.removeTap(onBus: 0); throw error }
    }
    #if DEBUG
    /// Geluid uit een bestand, veel sneller dan echt.
    init(proef u: URL, naar b: Band) {
        proef = Task.detached {
            guard let a = try? AVAudioFile(forReading: u), let buf = AVAudioPCMBuffer(pcmFormat: a.processingFormat, frameCapacity: 4800) else { return }
            while !Task.isCancelled, (try? a.read(into: buf, frameCount: 4800)) != nil, buf.frameLength > 0 { b.neem(Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))), hz: a.processingFormat.sampleRate); try? await Task.sleep(for: .milliseconds(Proef.echt ? 100 : 5)) }
        }
    }
    #endif
    func stop() { proef?.cancel(); if proef == nil { motor.inputNode.removeTap(onBus: 0); motor.stop() } }
}
