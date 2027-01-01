import AppKit
import AVFoundation
import EventKit
import GesprekkenKit
import Observation
import ServiceManagement

/// Let op of er ergens een gesprek begint, neemt het op en levert het versleuteld in. Werkt ook als de kluis op slot is.
@MainActor @Observable final class Opnemer {
    enum Staat: Equatable {
        case rust
        /// Er is een gesprek bezig in deze app; opnemen?
        case vraag(String)
        case loopt
        case klaar(String, Double)
    }
    private(set) var staat: Staat = .rust
    private(set) var titel = ""
    private(set) var duur = 0.0
    private(set) var pauze = false
    /// Hoe hard het nu klinkt, van 0 tot 1: jij en de anderen.
    private(set) var luid: (ik: Double, anderen: Double) = (0, 0)
    private(set) var melding: String?
    private(set) var id: String?
    private(set) var tafel = false
    var fout: String?
    var loopt: Bool { staat == .loopt }

    /// Apps waarbij de opname vanzelf begint.
    private(set) var altijd = Set(UserDefaults.standard.stringArray(forKey: "altijdOpnemen") ?? [])
    private(set) var nooit = Set(UserDefaults.standard.stringArray(forKey: "nooitOpnemen") ?? [])
    var letOp = UserDefaults.standard.object(forKey: "letOpGesprekken") as? Bool ?? true { didSet { UserDefaults.standard.set(letOp, forKey: "letOpGesprekken"); if !letOp, case .vraag = staat { staat = .rust } } }

    /// Begint en stopt vanzelf met een gesprek in een vergaderapp. Bij andere apps wordt eerst gevraagd.
    var vanzelfAan = UserDefaults.standard.object(forKey: "vanzelfOpnemen") as? Bool ?? Uitgave.vanzelf { didSet { UserDefaults.standard.set(vanzelfAan, forKey: "vanzelfOpnemen") } }

    /// Wat er gebeurt als er een gesprek begint.
    enum Bijgesprek: String, CaseIterable { case vanzelf = "Vanzelf opnemen", vraag = "Eerst vragen", niets = "Niets doen" }
    var bijGesprek: Bijgesprek { get { !letOp ? .niets : vanzelfAan ? .vanzelf : .vraag } set { letOp = newValue != .niets; vanzelfAan = newValue == .vanzelf } }

    /// Wat er uit de opname wordt gehaald. Werkt meteen, ook midden in een gesprek.
    var keuze = Opnemer.bewaardeKeuze { didSet { UserDefaults.standard.set([keuze.echo, keuze.ruis, keuze.ruisAnderen], forKey: "schoonmaak"); band?.zet(keuze) } }
    private static var bewaardeKeuze: Schoonmaak.Keuze { guard let a = UserDefaults.standard.array(forKey: "schoonmaak") as? [Bool], a.count == 3 else { return .init() }; return .init(echo: a[0], ruis: a[1], ruisAnderen: a[2]) }
    /// Vaste microfoon; leeg is dezelfde als het gesprek of het systeem.
    var vasteMic = UserDefaults.standard.string(forKey: "microfoon") ?? "" { didSet { UserDefaults.standard.set(vasteMic, forKey: "microfoon") } }
    private var mic: Kern.Mic? { Kern.mics().first { $0.uid == vasteMic } }

    let live = Live()
    /// Waar opnames heen gaan. Nil zolang de kluis er niet is.
    var plek: Plek?
    @ObservationIgnored private var wacht = Overlegwacht()
    @ObservationIgnored private var klok: Timer?
    @ObservationIgnored private var vanger: Vanger?
    @ObservationIgnored private var band: Band?
    @ObservationIgnored private var start = Date.now
    @ObservationIgnored private var app: String?
    @ObservationIgnored private var vanzelf = false
    @ObservationIgnored private var verbonden = Date.now
    @ObservationIgnored private var mis = 0
    @ObservationIgnored private var weg: Task<Void, Never>?
    @ObservationIgnored private var gedaan: () -> Void = {}

    init(_ p: Plek?) {
        plek = p
        klok = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tik() } }
        klok?.tolerance = 0.3
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
    }
    #if DEBUG
    @ObservationIgnored var proefgeluid: [Vanger.Stuk]?
    #endif
    func bijKlaar(_ f: @escaping () -> Void) { gedaan = f }

    // MARK: Letten op gesprekken

    /// Van een hulpprogramma naar de app zelf: com.google.Chrome.helper hoort bij Chrome.
    static func hoofdapp(_ b: String) -> String {
        if b.hasPrefix("com.microsoft.teams2") { return "com.microsoft.teams2" }
        if b.hasPrefix("com.apple.WebKit") { return "com.apple.Safari" }
        if b == "com.apple.avconferenced" || b == "com.apple.TelephonyUtilities" { return "com.apple.FaceTime" }
        return b.range(of: ".helper", options: .caseInsensitive).map { String(b[..<$0.lowerBound]) } ?? b
    }
    static func naam(_ b: String) -> String {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) else { return "een andere app" }
        return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }
    private static func telt(_ b: String) -> Bool {
        if b.isEmpty || b.hasPrefix(Uitgave.familie) || b.hasPrefix("ai.krisp") { return false }
        return !b.hasPrefix("com.apple.") || ["com.apple.Safari", "com.apple.FaceTime"].contains(b)
    }

    private func tik() {
        live.kijk(keuze) { mic ?? Kern.besteMic(voor: []) }
        guard plek?.bestaat == true else { return }
        #if DEBUG
        guard loopt else { return }
        #endif
        let p = letOp || loopt ? Kern.processen() : []
        if letOp {
            var a: [String: (Bool, Bool)] = [:]
            for x in p { let b = Self.hoofdapp(x.bundel); if Self.telt(b) { let v = a[b] ?? (false, false); a[b] = (v.0 || x.mic, v.1 || x.geluid) } }
            hoor(wacht.kijk(a.map { .init(id: $0.key, mic: $0.value.0, geluid: $0.value.1) }, op: ProcessInfo.processInfo.systemUptime))
        }
        if loopt { bewaak(p) }
    }
    func hoor(_ n: Overlegwacht.Nieuws?) {
        switch n {
        case .begonnen(let b):
            if loopt { if app == nil, !tafel { app = b }; return }
            if nooit.contains(b) { return }
            if altijd.contains(b) || (vanzelfAan && Overlegwacht.vergadert(b)) { begin(app: b, vanzelf: true) } else { vraag(b) }
        case .voorbij(let b):
            if loopt, app == b { stop() } else if staat == .vraag(b) { staat = .rust }
        case nil: break
        }
    }
    /// De vraag gaat vanzelf weer weg, zodat hij niet blijft staan als je je scherm deelt.
    private func vraag(_ b: String) {
        weg?.cancel(); staat = .vraag(b)
        weg = Task { try? await Task.sleep(for: .seconds(15)); if !Task.isCancelled, staat == .vraag(b) { staat = .rust } }
    }
    func zetAltijd(_ b: String, _ aan: Bool) { if aan { altijd.insert(b); nooit.remove(b) } else { altijd.remove(b) }; bewaar() }
    func zetNooit(_ b: String, _ aan: Bool) { if aan { nooit.insert(b); altijd.remove(b); if staat == .vraag(b) { staat = .rust } } else { nooit.remove(b) }; bewaar() }
    private func bewaar() { UserDefaults.standard.set(altijd.sorted(), forKey: "altijdOpnemen"); UserDefaults.standard.set(nooit.sorted(), forKey: "nooitOpnemen") }
    func nietNu() { staat = .rust }

    // MARK: Opnemen

    func begin(app b: String? = nil, tafel t: Bool = false, vanzelf v: Bool = false) {
        guard !loopt else { return }
        #if DEBUG
        // De testbouw neemt nooit een echt gesprek op; die lijkt te veel op de gewone app.
        guard proefgeluid != nil else { fout = "Dit is de testversie en die neemt niets op. Open Manollo uit Programma's."; return }
        #endif
        Task {
            // macOS vraagt dit één keer; daarna staat het bij Privacy en beveiliging.
            #if DEBUG
            let mag = proefgeluid != nil ? true : await AVCaptureDevice.requestAccess(for: .audio)
            #else
            let mag = await AVCaptureDevice.requestAccess(for: .audio)
            #endif
            guard !loopt else { return }
            fout = nil; mis = 0
            do {
                guard let plek, plek.bestaat else { throw Fout("De kluis is er niet. Open Manollo om te zien waarom.") }
                app = b ?? wacht.bezig; tafel = t; vanzelf = v; start = .now
                let afspraak = t ? nil : Agenda.nu()
                titel = afspraak?.titel ?? (t ? "Gesprek aan tafel" : app.map { "Gesprek in \(Self.naam($0))" } ?? "Opname")
                let id = Opnames.nieuweId(), pub = try KluisMeta.openbaar(plek), f = try Opnamebestand(plek.postvak.appendingPathComponent(id + ".gspa"))
                var p = Pakket(bronId: id, titel: titel, start: start, duur: 0)
                p.bron = "opname"; p.aanwezigen = afspraak?.wie ?? []; p.audio = .init(bestand: id + ".gspa", sleutel: f.sleutel, lengte: 0, uti: AudioSoort.opname)
                try Opnames.begin(p, plek: plek, openbaar: pub)
                self.id = id; band = Band(f, p, pub, keuze); duur = 0; pauze = false; melding = mag ? nil : "De microfoon staat uit voor Manollo."
                do { try verbind(mag) } catch { Opnames.gooiWeg(id, plek: plek); band = nil; self.id = nil; throw error }
                weg?.cancel(); staat = .loopt
            } catch { fout = error.localizedDescription; staat = .rust }
        }
    }
    private func verbind(_ mag: Bool = true) throws {
        #if DEBUG
        // Verzonnen geluid, twintig keer zo snel, zonder microfoon.
        if let g = proefgeluid { let b = band!; Task.detached { for x in g { if b.klaar { break }; b.neem(x); try? await Task.sleep(for: .milliseconds(5)) } }; return }
        #endif
        vanger?.stop(); vanger = nil
        let b = band!, mic = mag ? mic ?? Kern.besteMic(voor: Kern.processen().filter { Self.hoofdapp($0.bundel) == app }) : nil
        b.andereMic(); verbonden = .now
        // Komt er met het computergeluid erbij niets binnen, dan om en om alleen de microfoon: die mag nooit wegvallen.
        let computer = mic == nil || mis % 2 == 0
        vanger = try Vanger(mic: mic, computer: computer) { b.neem($0) }
    }
    /// Elke seconde: loopt de tijd door, is de microfoon gewisseld, komt er echt geluid binnen?
    private func bewaak(_ p: [Kern.Proces]) {
        guard let b = band else { return }
        let s = b.stand(); duur = s.duur; luid = (s.ik, s.anderen)
        if let f = s.fout { fout = "De opname is gestopt: \(f)"; stop(); return }
        #if DEBUG
        if proefgeluid != nil { return }
        #endif
        let magMic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let mic = magMic ? mic ?? Kern.besteMic(voor: p.filter { Self.hoofdapp($0.bundel) == app }) : nil
        let wissel = mic?.uid != vanger?.mic?.uid
        if s.sindsLaatste < 1, -verbonden.timeIntervalSinceNow > 2 { if vanger?.metComputer == true { mis = 0 } }
        // Niet elke seconde opnieuw: een verbinding heeft even nodig om op gang te komen.
        if wissel || s.sindsLaatste > 2.5 && -verbonden.timeIntervalSinceNow > 3 { if !wissel { mis += 1 }; do { try verbind(magMic) } catch { melding = "Er komt even geen geluid binnen." } }
        else if !magMic { melding = "De microfoon staat uit voor Manollo." }
        else if vanger?.metComputer == false { melding = "Alleen je microfoon wordt opgenomen: het computergeluid komt niet door." }
        else if s.stilComputer > 15, p.contains(where: { $0.geluid && Self.telt(Self.hoofdapp($0.bundel)) }) { melding = "Je hoort de anderen niet terug: computergeluid staat uit voor Manollo." }
        else { melding = nil }
        // Vergeten uit te zetten: een kwartier helemaal niets, of zes uur lang.
        if app == nil, s.stil > 900 || duur > 6 * 3600 { stop() }
    }
    func zetPauze(_ p: Bool) { pauze = p; band?.pauzeer(p) }
    func stop() {
        guard loopt, let b = band, let plek, let id else { return }
        vanger?.stop(); vanger = nil; band = nil; self.id = nil; luid = (0, 0)
        do {
            let p = try b.sluit(titel: titel)
            // Een tel opgehangen of verkeerd gebeld: niet bewaren wat niemand vroeg.
            if p.duur < (vanzelf ? 15 : 1) { Opnames.gooiWeg(id, plek: plek); staat = .rust; if !vanzelf { fout = "Er kwam geen geluid binnen, dus er is niets bewaard." }; return }
            try Opnames.klaar(p, plek: plek, openbaar: b.pub); staat = .klaar(titel, p.duur); gedaan()
            weg = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled, case .klaar = staat { staat = .rust } }
        } catch { fout = "De opname kon niet worden afgesloten: \(error.localizedDescription) Bij het openen van de kluis wordt ze alsnog gered."; staat = .rust }
    }
    /// Stoppen en niets bewaren.
    func gooiWeg() { guard loopt, let plek, let id else { return }; vanger?.stop(); vanger = nil; band = nil; self.id = nil; Opnames.gooiWeg(id, plek: plek); staat = .rust }
    func hernoem(_ t: String) { let t = t.trimmingCharacters(in: .whitespaces); if !t.isEmpty { titel = t } }

    static var bijInloggen: Bool { get { SMAppService.mainApp.status == .enabled } set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } }
    static func openPrivacy() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
}

/// De lopende opname zelf, op de draad van het geluid.
private final class Band: @unchecked Sendable {
    let pub: Data
    private let slot = NSLock(), f: Opnamebestand, p: Pakket
    private(set) var klaar = false
    private var pauze = false, ik: Float = 0, anderen: Float = 0, fout: String?, laatste = Date.now, hoorbaar = Date.now, computer = Date.now
    private var schoon: Schoonmaak, keuze: Schoonmaak.Keuze, vers = true
    init(_ f: Opnamebestand, _ p: Pakket, _ pub: Data, _ k: Schoonmaak.Keuze) { self.f = f; self.p = p; self.pub = pub; keuze = k; schoon = .init(k) }
    func zet(_ k: Schoonmaak.Keuze) { slot.withLock { keuze = k; schoon.keuze = k } }
    /// Een andere microfoon klinkt anders: dan leert het echofilter opnieuw.
    func andereMic() { slot.withLock { if !vers { leeg(); schoon = .init(keuze); vers = true } } }
    private func leeg() { if let r = try? schoon.rest() { try? f.voegToe(mic: r.mic, anderen: r.anderen, hz: Schoonmaak.maat) } }
    private static func top(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }
    func neem(_ s: Vanger.Stuk) {
        slot.lock(); defer { slot.unlock() }
        let nu = Date.now, a = Self.top(s.mic), b = Self.top(s.anderen); anderen = max(anderen, b)
        if max(a, b) > 0.01 { hoorbaar = nu }; if b > 0 { computer = nu }
        if klaar { return }
        do {
            // Was de microfoon even weg, dan blijft de tijd kloppen.
            let gat = nu.timeIntervalSince(laatste); laatste = nu
            if pauze { return }
            if gat > 0.5, f.frames > 0 { try f.stilte(gat) }
            vers = false
            // Lukt het schoonmaken niet, dan is het gewone geluid altijd nog beter dan niets.
            if let r = try? schoon.neem(mic: s.mic, anderen: s.anderen, hz: s.hz) { ik = max(ik, Self.top(r.mic)); try f.voegToe(mic: r.mic, anderen: r.anderen, hz: Schoonmaak.maat) }
            else { ik = max(ik, a); try f.voegToe(mic: s.mic, anderen: s.anderen, hz: s.hz) }
        } catch { fout = error.localizedDescription }
    }
    func pauzeer(_ p: Bool) { slot.withLock { pauze = p; if !p { laatste = .now; hoorbaar = .now } } }
    struct Stand { let duur, ik, anderen, sindsLaatste, stil, stilComputer: Double, fout: String? }
    func stand() -> Stand {
        slot.withLock {
            defer { ik = 0; anderen = 0 }
            func d(_ x: Float) -> Double { x <= 0 ? 0 : max(0, min(1, (20 * log10(Double(x)) + 50) / 50)) }
            return .init(duur: f.duur, ik: d(ik), anderen: d(anderen), sindsLaatste: -laatste.timeIntervalSinceNow, stil: pauze ? 0 : -hoorbaar.timeIntervalSinceNow, stilComputer: pauze ? 0 : -computer.timeIntervalSinceNow, fout: fout)
        }
    }
    func sluit(titel: String) throws -> Pakket {
        try slot.withLock { klaar = true; leeg(); try f.sluit(); var q = p; q.titel = titel; q.duur = f.duur; q.einde = .now; q.audio?.lengte = f.lengte; return q }
    }
}

/// De titel en de genodigden uit je agenda, zoals Krisp doet. Alleen als je dat aanzet.
enum Agenda {
    private static let winkel = EKEventStore()
    static var aan: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static func vraag() async -> Bool { (try? await winkel.requestFullAccessToEvents()) ?? false }
    static func nu(_ d: Date = .now) -> (titel: String, wie: [String])? {
        guard aan else { return nil }
        let e = winkel.events(matching: winkel.predicateForEvents(withStart: d.addingTimeInterval(-3600 * 4), end: d.addingTimeInterval(900), calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > d && $0.startDate < d.addingTimeInterval(900) && $0.status != .canceled }
        // Een afspraak met anderen gaat voor, daarna wat het dichtst bij nu begon.
        guard let b = e.min(by: { (($0.attendees?.count ?? 0) > 1 ? 0 : 1, abs($0.startDate.timeIntervalSince(d))) < (($1.attendees?.count ?? 0) > 1 ? 0 : 1, abs($1.startDate.timeIntervalSince(d))) }), let t = b.title, !t.isEmpty else { return nil }
        return (t, (b.attendees ?? []).compactMap { $0.name ?? $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: "") })
    }
}
