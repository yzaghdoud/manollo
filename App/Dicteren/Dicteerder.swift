import AppKit
import AVFoundation
import GesprekkenKit
import Observation
import Spraak

/// Toets ingedrukt houden, praten, loslaten. Werkt ook als de kluis op slot is.
@MainActor @Observable final class Dicteerder {
    enum Staat: Equatable {
        case rust
        /// `vast`: loopt door nadat je de toets loslaat.
        case luistert(vast: Bool)
        case verwerkt
        case geplaatst
        /// De tekst kon niet op zijn plek komen, of dat is niet te zien. Hij staat klaar om te kopiëren.
        case klaar(Plaatser.Reden?)
        case melding(String)
    }
    private(set) var staat: Staat = .rust { didSet { if staat != oldValue { toets.vangEscape(bezig) } } }
    private(set) var duur = 0.0
    /// Hoe hard je stem binnenkomt, de laatste tellen. De nieuwste staat achteraan.
    private(set) var luid = [Double](repeating: 0, count: 26)
    /// Of er de laatste twee tellen iets te horen was.
    private(set) var hoort = true
    private(set) var micNaam = ""
    private(set) var laatste: String?
    /// De app waarin je dicteerde. Alleen daarvoor vraagt Manollo toestemming.
    private(set) var doel: (naam: String, id: String?)?
    private(set) var toetsWerkt = true
    var bezig: Bool { switch staat { case .luistert, .verwerkt: true; default: false } }
    var luistert: Bool { if case .luistert = staat { true } else { false } }

    // MARK: Instellingen

    private static func stand<T>(_ k: String, _ d: T) -> T { UserDefaults.standard.object(forKey: "dicteren." + k) as? T ?? d }
    private static func zet(_ k: String, _ v: Any) { UserDefaults.standard.set(v, forKey: "dicteren." + k) }
    var aan = Dicteerder.stand("aan", Uitgave.vanzelf) { didSet { Self.zet("aan", aan); if !aan { breekAf() }; zetToets() } }
    var combinatie = UserDefaults.standard.data(forKey: "dicteren.toets").flatMap { try? JSONDecoder().decode(Dicteertoets.self, from: $0) } ?? .init() { didSet { if let d = try? JSONEncoder().encode(combinatie) { Self.zet("toets", d) }; zetToets() } }
    /// "eh" en herhalingen weghalen.
    var schoon = Dicteerder.stand("schoon", true) { didSet { Self.zet("schoon", schoon) } }
    /// Hoe lang dictaten blijven staan; zie Bewaartermijn.
    var dagen = Dicteerder.stand("dagen", Bewaartermijn.standaard) { didSet { Self.zet("dagen", dagen) } }
    /// Terwijl je in Instellingen een toets kiest, mag die niet al gaan dicteren.
    var kiestToets = false { didSet { zetToets() } }

    @ObservationIgnored private let toets = Sneltoets()
    @ObservationIgnored private let motor: Dicteermotor?
    @ObservationIgnored private var vanger: Vanger?
    @ObservationIgnored private var oor: Oor?
    @ObservationIgnored private var ronde = 0
    @ObservationIgnored private var neer = Date.distantPast
    @ObservationIgnored private var weg: Task<Void, Never>?
    @ObservationIgnored private var tik: Task<Void, Never>?
    @ObservationIgnored private var vrij: Task<Void, Never>?
    @ObservationIgnored private var klok: Timer?
    @ObservationIgnored private var krap: DispatchSourceMemoryPressure?
    @ObservationIgnored var plek: Plek?
    @ObservationIgnored var vasteMic: () -> String = { "" }
    /// De woordenlijst: uit de open kluis, of uit de kopie voor als die op slot is.
    @ObservationIgnored var woorden: () -> [Woordregel] = { [] }
    @ObservationIgnored var bijBewaard: () -> Void = {}
    #if DEBUG
    /// In de testbouw gaat de microfoon nooit aan.
    @ObservationIgnored var proefgeluid: [Float]?
    @ObservationIgnored var proeftempo = false
    @ObservationIgnored var proefdoel: ((String) async -> Plaatser.Uitkomst)?
    #endif
    /// Korter is een tik, langer is ingedrukt houden.
    private static let tikduur = 0.3, langst = 15 * 60.0

    init() {
        motor = Spraakmodel.aanwezig.first.map { .init(Spraakmodel.map.appendingPathComponent($0.bestand)) }
        toets.neer = { [weak self] in self?.ingedrukt() }; toets.los = { [weak self] in self?.losgelaten() }
        toets.escape = { [weak self] in self?.breekAf() }; toets.anders = { [weak self] in self?.typte() }
        zetToets()
        // Raakt het geheugen vol, dan gaat het model er meteen uit.
        let k = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        k.setEventHandler { [weak self] in MainActor.assumeIsolated { if let self, !self.bezig { self.motor?.leeg() } } }; k.resume(); krap = k
        for (c, n) in [(DistributedNotificationCenter.default() as NotificationCenter, Notification.Name("com.apple.screenIsLocked")), (NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification)] {
            c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.schermOpSlot() } }
        }
    }
    func zetToets() { toetsWerkt = toets.zet(aan && !kiestToets && motor != nil ? combinatie : nil) }

    // MARK: Toets

    func ingedrukt() {
        switch staat {
        case .luistert(let vast):
            // Tweede tik: vastzetten. Was het al vast, dan is dit stoppen.
            if vast { stop() } else if tik != nil { tik?.cancel(); tik = nil; zetVast() }
        case .verwerkt: break
        default: neer = .now; begin()
        }
    }
    func losgelaten() {
        guard case .luistert(vast: false) = staat, tik == nil else { return }
        if Date.now.timeIntervalSince(neer) >= Self.tikduur { stop(); return }
        tik = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled, let self else { return }
            self.tik = nil; self.staak(); self.meld("Houd \(self.combinatie.naam) ingedrukt en praat. Twee keer tikken zet het vast.")
        }
    }
    private func typte() { if case .luistert(vast: false) = staat { staak(); staat = .rust } }
    func zetVast() { if luistert { staat = .luistert(vast: true) } }

    // MARK: Opnemen

    private func begin() {
        weg?.cancel(); weg = nil; vrij?.cancel()
        guard let motor else { return meld("Het spraakmodel ontbreekt in de app.") }
        #if !DEBUG
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            Task { let g = await AVCaptureDevice.requestAccess(for: .audio); meld(g ? "De microfoon staat aan. Houd \(combinatie.naam) ingedrukt en praat." : "Zonder microfoon kan de app je niet horen.") }; return
        default: return meld("De microfoon staat uit voor deze app. Zet hem aan bij Systeeminstellingen, Privacy en beveiliging, Microfoon.")
        }
        #endif
        ronde += 1; let r = ronde; motor.begin()
        duur = 0; luid = .init(repeating: 0, count: luid.count); hoort = true; staat = .luistert(vast: false)
        let o = Oor { motor.voegToe($0) }; oor = o; let begonnen = Date.now
        var geluid = begonnen
        klok?.invalidate()
        klok = .scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, self.ronde == r, self.luistert else { return }
            let v = o.sterkte(); self.luid.removeFirst(); self.luid.append(v); if v > 0.12 { geluid = .now }
            self.hoort = Date.now.timeIntervalSince(geluid) < 2; self.duur = Date.now.timeIntervalSince(begonnen)
            if self.duur > Self.langst { self.stop() }
        } }
        #if DEBUG
        if let p = proefgeluid, proeftempo { Task.detached { let t = Date(); for i in stride(from: 0, to: p.count, by: 1600) { o.neem(Array(p[i..<min(p.count, i + 1600)]), 16_000); let w = Double(i + 1600) / 16_000 - Date().timeIntervalSince(t); if w > 0 { try? await Task.sleep(for: .seconds(w)) } } } }
        else if let p = proefgeluid { micNaam = "proef"; for i in stride(from: 0, to: p.count, by: 1600) { o.neem(Array(p[i..<min(p.count, i + 1600)]), 16_000) } }
        #else
        let vast = vasteMic()
        // Het apparaat starten duurt even; dat mag de toets niet ophouden.
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                guard let m = Kern.mics().first(where: { $0.uid == vast }) ?? Kern.besteMic(voor: []) else { throw Fout("Er is geen microfoon gevonden.") }
                let v = try Vanger(mic: m, computer: false) { o.neem($0.mic, $0.hz) }
                await self?.gestart(v, m.naam, r)
            } catch { await self?.mislukt(error.localizedDescription, r) }
        }
        #endif
    }
    private func gestart(_ v: Vanger, _ n: String, _ r: Int) { guard r == ronde, luistert else { Task.detached { v.stop() }; return }; vanger = v; micNaam = n }
    private func mislukt(_ t: String, _ r: Int) { guard r == ronde else { return }; staak(); meld(t) }
    private func zetUit() async { klok?.invalidate(); klok = nil; guard let v = vanger else { return }; vanger = nil; await Task.detached(priority: .userInitiated) { v.stop() }.value }
    private func staak() { ronde += 1; tik?.cancel(); tik = nil; motor?.breekAf(); oor = nil; Task { await zetUit() }; ruimLater() }
    func breekAf() { guard bezig else { return }; staak(); staat = .rust }

    // MARK: Uitschrijven

    func stop(plaats: Bool = true) {
        guard luistert, let motor else { return }
        tik?.cancel(); tik = nil
        let r = ronde, app = NSWorkspace.shared.frontmostApplication, lengte = duur, begonnen = Date.now.addingTimeInterval(-duur); staat = .verwerkt
        Task {
            // De laatste klank is nog onderweg van de microfoon.
            try? await Task.sleep(for: .milliseconds(120)); await zetUit(); oor?.sluit(); oor = nil
            do {
                guard let ruw = try await motor.klaar(), r == ronde else { return }
                ruimLater()
                guard let tekst = await maakAf(ruw) else { return meld("Ik heb niets verstaan.") }
                guard r == ronde else { return }
                laatste = tekst; doel = app.map { ($0.localizedName ?? "deze app", $0.bundleIdentifier) }; bewaar(.init(op: begonnen, duur: lengte, tekst: tekst, gehoord: ruw, app: app?.localizedName ?? ""))
                let u = plaats ? await zetNeer(tekst + (tekst.hasSuffix("\n") ? "" : " "), app) : .klaar(.andereApp)
                guard r == ronde else { return }
                switch u {
                case .geplaatst(zeker: true): staat = .geplaatst; verdwijn(na: 1)
                case .geplaatst(zeker: false): staat = .klaar(nil); verdwijn(na: 8)
                case .klaar(let w): staat = .klaar(w)
                }
            } catch { if r == ronde { meld(error.localizedDescription) } }
        }
    }
    private func zetNeer(_ t: String, _ app: NSRunningApplication?) async -> Plaatser.Uitkomst {
        #if DEBUG
        if let proefdoel { return await proefdoel(t) }
        #endif
        return await Plaatser.plaats(t, in: app)
    }
    /// Opschonen en de woordenlijst. Nil als er niets overblijft.
    func maakAf(_ ruw: String) async -> String? {
        let l = Woordenlijst(woorden()), t = l.verbeter(schoon ? Dicteertekst.schoon(ruw) : ruw, blokken: true, gewoon: Woordenboek.gewoon)
        return t.contains { $0.isLetter || $0.isNumber } ? t : nil
    }
    private func bewaar(_ d: Dictaat) {
        guard dagen != Bewaartermijn.niet, let plek, plek.bestaat else { return }
        do { try Dictaatbus.leverIn(d, plek: plek, openbaar: KluisMeta.openbaar(plek)); bijBewaard() } catch { NSLog("Dictaat niet bewaard: \(error.localizedDescription)") }
    }

    // MARK: Venster

    func meld(_ t: String) { staat = .melding(t); verdwijn(na: 5) }
    func sluit() { weg?.cancel(); if !bezig { staat = .rust } }
    func kopieer(_ t: String? = nil) { guard let t = t ?? laatste else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); sluit() }
    private func verdwijn(na s: Double) { weg?.cancel(); let was = staat; weg = Task { [weak self] in try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled, let self, self.staat == was { self.staat = .rust } } }
    /// Bij vergrendelen verdwijnt ook het laatste dictaat uit beeld en uit het geheugen.
    func vergeet() { laatste = nil; doel = nil; if case .klaar = staat { sluit() } }
    private func schermOpSlot() { if luistert { stop(plaats: false) } }

    // MARK: Geheugen

    /// Na tien minuten zonder dicteren gaat het model uit het geheugen.
    private func ruimLater() { vrij?.cancel(); vrij = Task { [weak self] in try? await Task.sleep(for: .seconds(600)); if !Task.isCancelled { self?.motor?.leeg() } } }
    func leegNu() { staak(); motor?.leegNu() }
    #if DEBUG
    func proefstand(_ n: String) {
        laatste = "Kun je Nieuwenhuizen morgen even bellen over de offerte? Ik wil graag dat de planning volgende week klaar is."; micNaam = "MacBook Pro-microfoon"; duur = 7; doel = ("Teams", nil)
        luid = (0..<luid.count).map { i in n == "stil" ? 0 : 0.18 + 0.7 * abs(sin(Double(i) * 0.9) * cos(Double(i) * 0.23)) }; hoort = n != "stil"
        staat = switch n { case "vast": .luistert(vast: true); case "verwerkt": .verwerkt; case "geplaatst": .geplaatst; case "ver": .klaar(nil); case "recht": .klaar(.geenToestemming); case "klaar": .klaar(.nietGelukt); case "melding": .melding("Houd \(combinatie.naam) ingedrukt en praat. Twee keer tikken zet het vast."); default: .luistert(vast: false) }
    }
    var modelGeladen: Bool { motor?.geladen ?? false }
    #endif
}

/// Zet het geluid van de microfoon om naar wat het model wil, en meet hoe hard je praat. Draait op de draad van de microfoon.
final class Oor: @unchecked Sendable {
    private let slot = NSLock(), geef: ([Float]) -> Void
    private var om: AVAudioConverter?, maat = 0.0, top: Float = 0, dicht = false
    private static let uit = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    init(_ g: @escaping ([Float]) -> Void) { geef = g }
    func neem(_ m: [Float], _ hz: Double) {
        let r: [Float] = slot.withLock {
            guard !dicht, !m.isEmpty else { return [] }
            top = max(top, (m.reduce(0) { $0 + $1 * $1 } / Float(m.count)).squareRoot())
            if hz == 16_000 { return m }
            let f = AVAudioFormat(standardFormatWithSampleRate: hz, channels: 1)!
            if om == nil || maat != hz { om = AVAudioConverter(from: f, to: Self.uit); maat = hz }
            guard let om, let a = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(m.count)), let b = AVAudioPCMBuffer(pcmFormat: Self.uit, frameCapacity: AVAudioFrameCount(Double(m.count) * 16_000 / hz) + 64) else { return [] }
            a.frameLength = AVAudioFrameCount(m.count); m.withUnsafeBufferPointer { a.floatChannelData![0].update(from: $0.baseAddress!, count: m.count) }
            var op = false; _ = om.convert(to: b, error: nil) { _, s in if op { s.pointee = .noDataNow; return nil }; op = true; s.pointee = .haveData; return a }
            return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        }
        if !r.isEmpty { geef(r) }
    }
    /// Van 0 tot 1, zoals je oor het hoort: fluisteren is al te zien.
    func sterkte() -> Double { let t = slot.withLock { defer { top = 0 }; return top }; return max(0, min(1, (20 * log10(Double(t) + 1e-7) + 58) / 46)) }
    func sluit() { slot.withLock { dicht = true } }
}

/// Het Nederlandse en Engelse woordenboek van macOS. Zo blijven "nieuwe huizen" gewoon nieuwe huizen.
enum Woordenboek {
    nonisolated(unsafe) private static var kent: [String: Bool] = [:]
    private static let slot = NSLock()
    static let gewoon: @Sendable (String) -> Bool = { w in
        if let k = slot.withLock({ kent[w] }) { return k }
        @Sendable func kijk() -> Bool { MainActor.assumeIsolated { ["nl", "en"].contains { NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound } } }
        let k = Thread.isMainThread ? kijk() : DispatchQueue.main.sync(execute: kijk)
        slot.withLock { kent[w] = k }; return k
    }
}
