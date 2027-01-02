import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import GesprekkenKit
import LocalAuthentication
import Spraak

enum Keuze: Hashable { case gesprekken(Filter), acties, dictaten, woorden }
enum Tab: String, CaseIterable { case notities = "Notities", transcript = "Transcript", acties = "Acties" }

@MainActor @Observable final class Model {
    enum Staat: Equatable { case geenKluis, vergrendeld, open, kapot(String), plekWeg(String), verhuist(Double) }
    private(set) var staat: Staat = .vergrendeld
    var fout: String?
    var herstelcode: String?
    let importeur = Importeur()
    /// De kopie die na een verhuizing nog op de oude plek staat.
    private(set) var oudeKopie: Plek?
    private let proef: Bool
    var toonControle = false
    var toonWachtwoord = false
    var bezig = false

    private(set) var archief: Archief?
    private var master: Data?
    /// Ging het scherm op slot tijdens het verhuizen, dan gaat de kluis daarna niet vanzelf open.
    private var slotGevraagd = false
    private(set) var plek: Plek?
    let speler = Speler()
    let schrijver = Schrijver()
    let opnemer: Opnemer
    let iphone = Iphonelijn()
    private var paneel: Paneelbaas?
    // Dicteren
    let dicteerder = Dicteerder()
    private var dicteerbaas: Dicteerbaas?
    private(set) var dictaten: [Dictaat] = []
    private(set) var woorden: [Woordregel] = []
    var dictaatkeuze: Set<String> = []
    /// 0 is een nieuw woord dat nog niet is bewaard.
    var woordkeuze: Int?
    private(set) var woordvragen: [Woordenlijst.Voorstel] = []
    private var opgeruimd = Date.distantPast
    /// Waarom een transcript niet lukte, per gesprek.
    private(set) var geenTranscript: [String: String] = [:]

    // Titels
    enum Titelstap: Equatable { case bezig, voorstel(String), bedacht(oud: String), mislukt(String) }
    private(set) var titelstap: [String: Titelstap] = [:]
    private var gehad: [String: [String]] = [:]
    private var titelwerk: Task<Void, Never>?
    private var titelrij: [String] = []
    // Samenvattingen
    private(set) var vatSamen: String?
    private(set) var geenSamenvatting: [String: String] = [:]
    private(set) var nogSamen = 0
    private var samenwerk: Task<Void, Never>?

    // Claude
    private(set) var claude = Claudetoegang()
    private(set) var lezingen: [Claudelezing] = []
    private(set) var reeksen: [Claudereeks] = []
    private var poort: Claudepoort?
    /// Welke Claude nu verbonden is, en wanneer dat voor het laatst zo was.
    private(set) var verbonden: [Claudecontact] = []
    private(set) var laatstVerbonden = (UserDefaults.standard.dictionary(forKey: "claudeContact") as? [String: Date]) ?? [:]
    private(set) var anderHulpprogramma = false
    private(set) var verbindingBezig = false
    /// Wat Claude wil terwijl de kluis op slot is; zolang dit gevuld is staat het ontgrendelvenster in beeld.
    private(set) var claudeWacht: String?
    private(set) var ontgrendelfout: String?
    /// Hoe vaak het wachtwoord niet klopte; het veld schudt dan.
    private(set) var misgelukt = 0
    func wisOntgrendelfout() { if ontgrendelfout != nil { ontgrendelfout = nil } }
    private var wachters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var wachtEinde: Task<Void, Never>?
    private var nietVoor = Date.distantPast
    private var ontgrendelbaas: Ontgrendelbaas?
    // Touch ID
    private(set) var vingerAan = false
    private var vinger: LAContext?

    private(set) var lijst: [Gesprek] = []
    private(set) var alle: [String: Gesprek] = [:]
    private(set) var mappen: [GesprekkenKit.Map] = []
    private(set) var tags: [GesprekkenKit.Tag] = []
    private(set) var acties: [Actie] = []
    private(set) var zonderMap = 0
    private var kleuren: [String: Int] = [:]
    var keuze: Keuze = .gesprekken(.alles) { didSet { if keuze != oldValue { kiest = false; voorKiezen = nil; herlaad() } } }
    var gekozen: String? { didSet { if gekozen != oldValue { openGesprek() }; if let g = gekozen { if selectie != [g] { selectie = [g] } } else if selectie.count == 1 { selectie = [] } } }
    /// Wat in de lijst is aangewezen; bij precies één gesprek staat dat rechts open.
    var selectie: Set<String> = [] { didSet { if selectie != oldValue { let g = selectie.count == 1 ? selectie.first : nil; if g != gekozen { gekozen = g }; if selectie.isEmpty { kiest = false } } } }
    /// Kiezen met de rondjes: een klik op een regel vinkt dan aan of uit in plaats van te openen.
    private(set) var kiest = false
    private var voorKiezen: String?
    func vinkAan(_ id: String) {
        if !kiest {
            kiest = true
            if selectie.count < 2 { voorKiezen = gekozen; selectie = [id]; return }
            voorKiezen = nil
        }
        if selectie.contains(id) { if selectie.count == 1 { klaarMetKiezen() } else { selectie.remove(id) } } else { selectie.insert(id) }
    }
    /// Terug naar het gesprek dat openstond voor je begon te kiezen.
    func klaarMetKiezen() {
        let v = voorKiezen; kiest = false; voorKiezen = nil
        selectie = v.flatMap { i in lijst.contains { $0.id == i } ? [i] : nil } ?? []
    }
    private(set) var nieuw = 0
    private(set) var inPrullenbak = 0
    /// Hoeveel binnengekomen gesprekken nog gecontroleerd en opgeborgen worden.
    private(set) var nogBinnen = 0
    private(set) var ronde = Ronde()
    struct Terug { let tekst: String, doe: () throws -> Void }
    private(set) var terug: Terug?
    private var terugWeg: Task<Void, Never>?
    private var verwerker: Task<Void, Never>?
    private(set) var inhoud: Inhoud?
    var tab: Tab = .notities
    /// Naar deze alinea scrollen (na een zoekopdracht).
    var doel: Int?
    var zoektekst = "" { didSet { if zoektekst != oldValue { zoek() } } }
    private(set) var treffers: [Treffer] = []
    /// Wie een naamloze spreker volgens de stem is.
    private(set) var voorstellen: [Int: Stemvoorstel] = [:]
    private(set) var stemmenAan = true
    /// Hoeveel gesprekken nog beluisterd worden voor de stemafdrukken.
    private(set) var stemmenBezig = 0
    private var luisteraar: Task<Void, Never>?

    var isOpen: Bool { staat == .open }
    var huidig: Gesprek? { gekozen.flatMap { g in alle[g] ?? lijst.first { $0.id == g } } }
    private var laatst = Date()
    private var klok: Timer?
    /// Na zoveel minuten zonder gebruik gaat de kluis op slot.
    var slotNa = UserDefaults.standard.object(forKey: "slotNa") as? Int ?? 15 { didSet { UserDefaults.standard.set(slotNa, forKey: "slotNa") } }
    /// Uit zichzelf gaat de kluis op slot als het scherm op slot gaat of de Mac slaapt. Hiermee blijft hij 8 of 12 uur open.
    private(set) var openhouden = Openhouden(uren: UserDefaults.standard.integer(forKey: "openUren"))
    func zetOpenUren(_ n: Int) { guard isOpen else { return }; openhouden.kies(n); UserDefaults.standard.set(openhouden.uren, forKey: "openUren") }
    var openTot: Date? { openhouden.rest().map { Date(timeIntervalSinceNow: Double($0.components.seconds)) } }
    /// Het wachtwoord staat helemaal uit: de kluis opent vanzelf en gaat niet op slot, tot jij het weer aanzet.
    private(set) var vrij = false
    /// Na drie keer mis vraagt de app toch om het wachtwoord, zodat je altijd naar binnen kunt.
    private var vrijMis = 0
    var opentVanzelf: Bool { vrij && vrijMis < 3 }
    private static let vrijMap = URL.applicationSupportDirectory.appendingPathComponent("Slot", isDirectory: true)
    func zetWachtwoordUit(_ geheim: String) async throws {
        guard let plek, let master else { throw Fout("Ontgrendel Manollo eerst.") }
        // Een ander achter je open Mac mag dit niet kunnen doen.
        try await Task.detached { guard (try? Kluis.open(plek, wachtwoord: geheim)) == master || (try? Kluis.open(plek, herstelcode: geheim)) == master else { throw Fout("Dit wachtwoord klopt niet.") } }.value
        try Vrij.zetAan(plek, in: Self.vrijMap, master: master); vrij = true; vrijMis = 0
    }
    func zetWachtwoordAan() throws { guard let plek else { return }; try Vrij.zetUit(plek, in: Self.vrijMap); vrij = false; laatst = Date() }
    private func openVrij() async {
        guard let plek, staat == .vergrendeld, opentVanzelf, !bezig, !schermDicht else { return }
        let m = Self.vrijMap; await werk(stil: true) { (try Vrij.open(plek, in: m), nil) }
        if !isOpen { vrijMis += 1 }
    }
    /// Het scherm gaat op slot of de Mac gaat slapen. Binnen de gekozen uren blijft de kluis dan open.
    func gaatWeg() { openhouden.weg = true; if vrij { return }; if !isOpen || openhouden.rest() == nil { vergrendel() } }
    /// Terug achter de Mac. Zijn de uren intussen om, dan gaat de kluis op slot voordat er iets te zien is.
    func isTerug() { if !vrij, isOpen, openhouden.weg, openhouden.rest() == nil { vergrendel() }; openhouden.weg = false }

    init() {
        var proef = false
        #if DEBUG
        proef = true // De testbouw komt nooit aan de echte kluis.
        #endif
        self.proef = proef
        opnemer = Opnemer(nil); zoekPlek()
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel, .rightMouseDown]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated {
                self.laatst = Date()
                // Spatiebalk speelt af, behalve als je aan het typen bent.
                if e.type == .keyDown, e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control]).isEmpty, self.isOpen, self.speler.klaar,
                   NSApp.keyWindow?.sheetParent == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) { self.speler.wissel(); return nil }
                return e
            }
        }
        paneel = Paneelbaas(opnemer); ontgrendelbaas = Ontgrendelbaas(self); opnemer.bijKlaar { [weak self] in self?.verwerkPostvak() }
        dicteerbaas = Dicteerbaas(dicteerder); dicteerder.vasteMic = { [opnemer] in opnemer.vasteMic }
        dicteerder.woorden = { [weak self] in guard let self else { return [] }; return self.isOpen ? self.woorden : self.plek.map(Woordkopie.lees) ?? [] }
        dicteerder.bijBewaard = { [weak self] in if self?.isOpen == true { self?.ruimDictaten() } }
        openPoort(); Task { await openVrij() }
        iphone.begin(plek: { [weak self] in guard let self else { return nil }; if case .verhuist = self.staat { return nil }; return self.plek.flatMap { $0.bestaat ? $0 : nil } }, binnen: { [weak self] in self?.haalIphoneBinnen() }); iphone.bijVerzoek = { [weak self] in self?.vraagLezer() }
        klok = .scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tik() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.slaapt = true; self?.gaatWeg() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.schermDicht = true; self?.gaatWeg() } }
        // Pas terug als de Mac wakker is en het scherm van het slot.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.slaapt = false; if !self.schermDicht { self.isTerug() } } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.schermDicht = false; if !self.slaapt { self.isTerug() } } }
    }
    @ObservationIgnored private var slaapt = false
    @ObservationIgnored private var schermDicht = false

    // MARK: Plek

    /// Zoekt de kluis op. Staat hij op een losse schijf die er niet is, dan blijft alles staan tot die terug is.
    private static let geenMap = "De map met je gesprekken is er nu niet. Er wordt niets opgenomen."
    func zoekPlek() {
        do { let p = try Bewaarplek.vind(proef: proef); neemPlek(p); if opnemer.fout == Self.geenMap { opnemer.fout = nil }; staat = p.bestaat ? .vergrendeld : .geenKluis; oudeKopie = Bewaarplek.oud(proef: proef) }
        catch let w as Bewaarplek.Weg { neemPlek(nil); staat = .plekWeg(w.pad); opnemer.fout = Self.geenMap }
        catch { neemPlek(nil); staat = .kapot(error.localizedDescription) }
    }
    private func neemPlek(_ p: Plek?) {
        plek = p; opnemer.plek = p; dicteerder.plek = p; vingerAan = p.map(Vinger.aan) ?? false; vrij = p.map { Vrij.aan($0, in: Self.vrijMap) } ?? false; vrijMis = 0
        importeur.koppel(p) { [weak self] b in guard let a = self?.archief else { throw Fout("Ontgrendel Manollo eerst.") }; return try a.aanmelding(b.rawValue) }
    }
    /// Een andere plek voor een nieuwe kluis. Nil is weer de standaardplek.
    func kiesNieuwePlek(_ m: URL?) {
        guard staat == .geenKluis else { return }
        do {
            guard let m else { try Bewaarplek.zet(nil); neemPlek(try Plek.standaard(proef: proef)); return }
            let p = Plek(map: m.appendingPathComponent(Verhuizing.mapnaam, isDirectory: true))
            if p.bestaat { try wijsAan(m); return }
            neemPlek(p)
        } catch { fout = error.localizedDescription }
    }
    /// Een kluis die er al staat, bijvoorbeeld op een schijf die een andere naam kreeg.
    func wijsAan(_ m: URL) throws {
        guard let p = [m, m.appendingPathComponent(Verhuizing.mapnaam, isDirectory: true)].map({ Plek(map: $0) }).first(where: \.bestaat) else { throw Fout("In deze map staat geen kluis van Manollo.") }
        try Bewaarplek.zet(p.map); zoekPlek()
    }
    var kanVerhuizen: String? {
        if !isOpen { return "Ontgrendel Manollo eerst." }
        if opnemer.loopt { return "Stop eerst de opname." }
        if importeur.druk { return "Wacht tot het importeren klaar is." }
        if oudeKopie != nil { return "Verwijder eerst de oude kopie." }
        if !proef, !NSRunningApplication.runningApplications(withBundleIdentifier: Uitgave.familie + ".importeur").isEmpty { return "Sluit eerst de losse Gesprekken Importeur." }
        return nil
    }
    /// Brengt alles naar een andere map. De oude kluis blijft staan tot de nieuwe met je eigen sleutel open is gegaan, en daarna tot je hem weghaalt.
    func verhuis(naar m: URL?) async throws {
        if let n = kanVerhuizen { throw Fout(n) }
        guard let van = plek, let sleutel = master else { return }
        let wasEigen = Bewaarplek.eigen, doel = try m?.appendingPathComponent(Verhuizing.mapnaam, isDirectory: true) ?? Bewaarplek.standaard(proef: proef)
        weak var dicht = archief
        vergrendel(); slotGevraagd = false; staat = .verhuist(0); neemPlek(nil)
        func terug() { neemPlek(van); staat = .vergrendeld }
        do {
            // Wachten tot het laatste werk op de achtergrond de database heeft losgelaten.
            for _ in 0..<300 where dicht != nil { try await Task.sleep(for: .milliseconds(200)) }
            guard dicht == nil else { throw Fout("Manollo is nog ergens mee bezig. Probeer het zo opnieuw.") }
            let nieuw = try await Task.detached(priority: .userInitiated) { [weak self] in
                try Verhuizing.kopieer(van, naar: doel) { d in Task { @MainActor in if let self, case .verhuist = self.staat { self.staat = .verhuist(d) } } }
            }.value
            let a: Archief
            do {
                a = try Archief(nieuw, master: sleutel); _ = try a.gesprekken()
                try Bewaarplek.zet(m == nil ? nil : nieuw.map)
                do { try Bewaarplek.onthoudOud(van, eigen: wasEigen); try Verhuizing.zetOpzij(van) } catch { try? Bewaarplek.zet(wasEigen ? van.map : nil); Bewaarplek.vergeetOud(); throw error }
            } catch { try? FileManager.default.removeItem(at: nieuw.map); throw error }
            neemPlek(nieuw); oudeKopie = van
            if slotGevraagd { staat = .vergrendeld } else { begin(a, sleutel) }
        } catch { terug(); if !slotGevraagd, let a = try? Archief(van, master: sleutel) { begin(a, sleutel) }; throw error }
    }
    func ruimOudeKopieOp() throws { guard let oudeKopie, let plek, isOpen else { return }; try Verhuizing.ruimOp(oudeKopie, nieuw: plek); Bewaarplek.vergeetOud(); self.oudeKopie = nil }

    private func tik() {
        if case .plekWeg = staat { zoekPlek(); return }
        if Date().timeIntervalSince(opgeruimd) > 900 { ruimDictaten() }
        if staat == .vergrendeld, opentVanzelf { Task { await openVrij() } }
        guard isOpen else { return }
        // De schijf met de kluis is losgehaald.
        if plek?.bestaat != true { vergrendel(); zoekPlek(); return }
        importeur.opTijd()
        // Tijdens uitschrijven op slot gaan zou het werk afbreken. Gaat het scherm op slot, dan stopt het wel.
        if speler.speelt || schrijver.bezig { laatst = Date() }
        if !vrij, openhouden.moetDicht(stil: Date().timeIntervalSince(laatst), na: slotNa) { vergrendel(); return }
        verwerkPostvak()
    }

    // MARK: Kluis

    func maakKluis(_ ww: String) async {
        guard let plek else { return }
        await werk { let r = try Kluis.maak(plek, wachtwoord: ww); return (r.master, r.herstelcode as String?) }
    }
    func ontgrendel(_ geheim: String, herstel: Bool, stil: Bool = false) async {
        guard let plek else { return }
        vinger?.invalidate()
        await werk(stil: stil) { (try herstel ? Kluis.open(plek, herstelcode: geheim) : Kluis.open(plek, wachtwoord: geheim), nil) }
        if herstel, isOpen { toonWachtwoord = true }
    }
    /// Alleen als de kluis open is: dan is de sleutel er, en weet de app dat jij het bent.
    func zetVinger(_ aan: Bool) throws {
        guard let plek, let master else { throw Fout("Ontgrendel Manollo eerst.") }
        defer { vingerAan = Vinger.aan(plek) }
        if aan { try Vinger.zetAan(plek, master: master) } else { try Vinger.zetUit(plek) }
    }
    func ontgrendelMetVinger(voorClaude: Bool = false) {
        guard let plek, vingerAan, !isOpen, !bezig, vinger == nil else { return }
        let c = LAContext(); c.localizedReason = voorClaude ? "je gesprekken te ontgrendelen voor Claude" : "je gesprekken te ontgrendelen"; c.localizedFallbackTitle = ""
        vinger = c; ontgrendelfout = nil
        Task {
            do {
                let sleutel = try await Task.detached(priority: .userInitiated) { try Vinger.open(plek, c) }.value
                vinger = nil
                // Terwijl het venster openstond kan het scherm op slot zijn gegaan, of de vraag voorbij zijn.
                guard !voorClaude || claudeWacht != nil else { return }
                await werk(stil: voorClaude) { (sleutel, nil) }
            } catch { vinger = nil; if !(error is Vinger.Afgebroken) { if voorClaude { ontgrendelfout = error.localizedDescription } else { fout = error.localizedDescription } } }
        }
    }
    /// `stil` zet een fout in het ontgrendelvenster in plaats van in een melding van de app.
    private func werk(stil: Bool = false, _ f: @escaping @Sendable () throws -> (Data, String?)) async {
        bezig = true; ontgrendelfout = nil; defer { bezig = false }
        do {
            let voor = plek, r = try await Task.detached(priority: .userInitiated, operation: f).value
            // Intussen kan de schijf los zijn gegaan of de kluis al open zijn.
            guard let p = plek, p.map == voor?.map, !isOpen else { return }
            let a = try Archief(p, master: r.0)
            // Pas nu ligt vast waar de nieuwe kluis staat.
            if r.1 != nil, p.map.standardizedFileURL != (try Bewaarplek.standaard(proef: proef)).standardizedFileURL { try Bewaarplek.zet(p.map) }
            herstelcode = r.1; begin(a, r.0)
        } catch { if stil { ontgrendelfout = error.localizedDescription; misgelukt += 1 } else { fout = error.localizedDescription } }
    }
    private func begin(_ a: Archief, _ sleutel: Data) {
        archief = a; master = sleutel; laatst = Date(); openhouden.geopend(); staat = .open; a.gewoon = Woordenboek.gewoon
        ruimDictaten(); herlaadWoorden()
        a.redOpnames(behalve: opnemer.id)
        herlaad(); verwerkPostvak(eerst: true)
        if gekozen == nil { gekozen = lijst.first?.id }
        claude = a.claude; lezingen = a.claudeLezingen; reeksen = (try? a.claudeReeksen()) ?? []; onthoudStand()
        vinger?.invalidate(); laatDoor(nil)
        // Lukte het zonder wachtwoord niet meer, dan maken we dat hier opnieuw in orde.
        if vrij, vrijMis > 0, let plek { try? Vrij.zetAan(plek, in: Self.vrijMap, master: sleutel) }; vrijMis = 0
        stemmenAan = a.stemmenAan; vraagLezer(); importeur.kijk(); meetAudio(); luister()
    }
    func vergrendel() {
        slotGevraagd = true; vinger?.invalidate(); laatDoor(Fout("Manollo is op slot gebleven."))
        openhouden.dicht()
        guard isOpen else { return }
        schrijver.stop(); geenTranscript = [:]; speler.leeg(); luisteraar?.cancel(); luisteraar = nil; stemmenBezig = 0; voorstellen = [:]
        verwerker?.cancel(); verwerker = nil; nogBinnen = 0; terugWeg?.cancel(); terug = nil; nieuw = 0; inPrullenbak = 0; selectie = []
        leeswerk?.cancel(); leeswerk = nil; titelwerk?.cancel(); titelwerk = nil; titelrij = []; samenwerk?.cancel(); samenwerk = nil; vatSamen = nil; nogSamen = 0; geenSamenvatting = [:]; titelstap = [:]; gehad = [:]; claude = .init(); lezingen = []; reeksen = []
        geprobeerd = []; archief = nil; master = nil; herstelcode = nil; inhoud = nil; gekozen = nil; zoektekst = ""; treffers = []
        lijst = []; alle = [:]; mappen = []; tags = []; acties = []; toonControle = false; toonWachtwoord = false; doel = nil
        dictaten = []; woorden = []; dictaatkeuze = []; woordkeuze = nil; woordvragen = []; dicteerder.vergeet()
        staat = .vergrendeld
    }
    /// `huidig` is het wachtwoord van nu of de herstelcode. Alleen direct na de herstelcode hoeft het niet nog een keer.
    func zetWachtwoord(_ nieuw: String, huidig: String?) async throws {
        guard let plek, let master else { throw Fout("Ontgrendel Manollo eerst.") }
        guard huidig != nil || toonWachtwoord else { throw Fout("Vul je huidige wachtwoord in.") }
        try await Task.detached {
            if let huidig, (try? Kluis.open(plek, wachtwoord: huidig)) != master, (try? Kluis.open(plek, herstelcode: huidig)) != master { throw Fout("Je huidige wachtwoord klopt niet.") }
            try Kluis.zetWachtwoord(plek, master: master, nieuw: nieuw)
        }.value
    }
    func nieuweHerstelcode() async throws -> String {
        guard let plek, let master else { throw Fout("Ontgrendel Manollo eerst.") }
        return try await Task.detached { try Kluis.nieuweHerstelcode(plek, master: master) }.value
    }

    // MARK: Inhoud

    var ontvangen: Ontvangen?
    @ObservationIgnored var leeswerk: Task<Void, Never>?
    @ObservationIgnored var leesvenster: NSAlert?
    /// Een opname die op de iPhone is afgebroken, wordt hier meteen gered.
    func haalIphoneBinnen() { guard let archief else { return }; archief.redOpnames(behalve: opnemer.id); verwerkPostvak() }

    private var gemeld = Set<String>()
    private var geprobeerd = Set<String>()
    /// Controleert en bergt op wat de importeur inleverde, en zet het in de goede map. Op de achtergrond: een eerste ronde kan uren zijn.
    private func verwerkPostvak(eerst: Bool = false) {
        guard let archief, let plek, verwerker == nil else { return }
        let r = Ronde.lees(plek); if r != ronde { ronde = r }
        let n = Postvak.wachtend(plek).count
        guard n > 0 || eerst else { return }
        nogBinnen = n
        verwerker = Task.detached(priority: .userInitiated) { [weak self] in
            let r = archief.verwerkPostvak(stop: { Task.isCancelled }) { nog in if nog % 5 == 0 { Task { @MainActor in self?.opgeborgen(archief, nog) } } }
            let o = Task.isCancelled ? 0 : (try? archief.orden()) ?? 0
            await self?.verwerkt(archief, r.nieuw + o, r.fouten)
        }
    }
    private func opgeborgen(_ a: Archief, _ nog: Int) { guard a === archief, verwerker != nil else { return }; nogBinnen = nog; herlaad() }
    private func verwerkt(_ a: Archief, _ n: Int, _ fouten: [String]) {
        guard a === archief else { return }
        verwerker = nil; nogBinnen = 0
        if let f = fouten.first, gemeld.insert(f).inserted { fout = f }
        if n > 0 { ververs(); if gekozen == nil, selectie.isEmpty { gekozen = lijst.first?.id }; meetAudio(); luister() }
        schrijfOpnamesUit(); werkNa()
    }
    /// Wat audio heeft maar geen transcript, krijgt dat vanzelf; ook als het Krisp niet lukte.
    private func schrijfOpnamesUit() {
        guard let archief, let model = Spraakmodel.aanwezig.first else { return }
        let ids = ((try? archief.nogUitTeSchrijven()) ?? []).filter { geprobeerd.insert($0).inserted }
        if !ids.isEmpty { schrijfUit(ids, met: [model]) }
    }

    // MARK: Verwijderen en verplaatsen

    private func bied(_ t: String, _ doe: @escaping () throws -> Void) {
        terugWeg?.cancel(); terug = Terug(tekst: t, doe: doe)
        terugWeg = Task { try? await Task.sleep(for: .seconds(12)); if !Task.isCancelled { terug = nil } }
    }
    func maakOngedaan() { guard let t = terug else { return }; terugWeg?.cancel(); terug = nil; probeer(t.doe); ververs() }
    private func telt(_ n: Int) -> String { n == 1 ? "1 gesprek" : "\(n) gesprekken" }
    /// Het gesprek dat na het weghalen open komt te staan.
    private func buur(_ ids: [String]) -> String? {
        let l = lijst.map(\.id), weg = Set(ids)
        guard let k = l.firstIndex(where: weg.contains) else { return l.first }
        return l[k...].first { !weg.contains($0) } ?? l[..<k].last
    }
    private func haalWeg(_ ids: [String], _ f: () throws -> Void) { let v = selectie.isSubset(of: ids) ? buur(ids) : gekozen; probeer(f); herlaad(); kiest = false; voorKiezen = nil; selectie = v.map { [$0] } ?? [] }
    func verwijder(_ ids: [String]) {
        guard let archief, !ids.isEmpty else { return }
        haalWeg(ids) { try archief.naarPrullenbak(ids); bied("\(telt(ids.count)) naar de prullenbak") { try archief.zetTerug(ids) } }
    }
    func zetTerug(_ ids: [String]) { guard let archief else { return }; terug = nil; haalWeg(ids) { try archief.zetTerug(ids) } }
    func wisDefinitief(_ ids: [String]) { guard let archief else { return }; terug = nil; haalWeg(ids) { try archief.wisDefinitief(ids) } }
    func verplaats(_ ids: [String], naar map: Int?) {
        guard let archief, !ids.isEmpty else { return }
        probeer {
            let was = try archief.plaatsen(ids); try archief.verplaats(ids, naar: map)
            bied("\(telt(ids.count)) \(map.flatMap { m in (try? archief.mappen())?.first { $0.id == m }?.naam }.map { "naar \($0)" } ?? "uit de map gehaald")") { try archief.herstel(was) }
        }
        let meer = selectie.count > 1 || kiest
        ververs()
        if meer { klaarMetKiezen() }
    }
    func nieuweMap(_ naam: String, met ids: [String]) { var m: Int?; probeer { m = try archief?.nieuweMap(naam) }; if let m, !ids.isEmpty { verplaats(ids, naar: m) } else { herlaad() } }
    func hernoemMap(_ id: Int, _ naam: String) { probeer { try archief?.hernoemMap(id, naam) }; ververs() }
    func verwijderMap(_ id: Int) { terug = nil; probeer { try archief?.verwijderMap(id) }; if keuze == .gesprekken(.map(id)) { keuze = .gesprekken(.alles) }; ververs() }
    func nagekeken(_ ids: [String]) { probeer { try archief?.nagekeken(ids) }; if nieuw == ids.count, keuze == .gesprekken(.nieuw) { keuze = .gesprekken(.alles) }; herlaad() }

    /// Op volgorde van aanmaken: een map houdt zijn kleur als er mappen bijkomen, en buren verschillen. Mappen in een groep delen hun kleur.
    func mapkleur(_ naam: String) -> Color { kleuren[GesprekkenKit.Map.groep(naam) ?? naam].map(Huis.map) ?? .secondary }
    private func telKleuren() { var k: [String: Int] = [:]; for f in mappen.sorted(by: { $0.id < $1.id }) { let n = f.groep ?? f.naam; if k[n] == nil { k[n] = k.count } }; kleuren = k }

    func herlaad() {
        guard let archief else { return }
        probeer {
            let a = try archief.gesprekken(); alle = Dictionary(uniqueKeysWithValues: a.map { ($0.id, $0) })
            if case .gesprekken(let f) = keuze, f != .alles { lijst = try archief.gesprekken(f) } else { lijst = a }
            mappen = try archief.mappen(); telKleuren(); tags = try archief.tags(); acties = try archief.acties(); voorstellen = try archief.stemvoorstellen(); zonderMap = try archief.aantalZonderMap(); nieuw = a.filter(\.nieuw).count; nakijken = a.filter(\.controle).count; inPrullenbak = try archief.inPrullenbak()
        }
        werkIphoneBij()
    }

    private func openGesprek() {
        speler.leeg(); inhoud = nil
        guard let archief, let id = gekozen else { return }
        probeer {
            let i = try archief.inhoud(id); inhoud = i
            if doel == nil { tab = i.notities.isEmpty && i.kernpunten.isEmpty && i.samenvatting == nil && !i.alineas.isEmpty ? .transcript : .notities }
            if let a = try archief.audio(id) { speler.laad(a.lezer, uti: a.uti) }
            // Zegt de titel niets, dan staat er meteen een voorstel klaar.
            if let g = alle[id], !g.eigen, g.heeftTranscript, Titelhulp.algemeen(g.titel), titelstap[id] == nil, Titelmaker.kan { stelTitelVoor(id) }
        }
    }
    func ververs() { if let archief, let id = gekozen { probeer { inhoud = try archief.inhoud(id) } }; herlaad() }
    private func probeer(_ f: () throws -> Void) { do { try f() } catch { fout = error.localizedDescription } }

    private func zoek() {
        guard let archief, zoektekst.count > 1 else { treffers = []; return }
        probeer { treffers = try archief.zoek(zoektekst) }
    }
    func open(_ t: Treffer) {
        doel = t.alinea
        if gekozen != t.gesprek { gekozen = t.gesprek }
        switch t.soort { case .transcript: tab = .transcript; case .actie: tab = .acties; case .notitie: tab = .notities; case .titel: break }
        if let a = t.alinea, let s = inhoud?.alineas.first(where: { $0.id == a })?.start { speler.naar(s) }
    }

    // MARK: Titels

    /// Eigen opnames zonder zinnige titel krijgen er vanzelf een. Titels uit Krisp of je agenda blijven staan.
    private func titelsVanzelf(_ klaar: String? = nil) {
        guard Titelmaker.kan else { return }
        for g in alle.values where g.eigen && g.heeftTranscript && (g.id == klaar || klaar == nil) && g.verwijderd == nil && Titelhulp.algemeen(g.titel) && titelstap[g.id] == nil { stelTitelVoor(g.id) }
    }
    func stelTitelVoor(_ id: String) {
        guard archief != nil else { return }
        guard Titelmaker.kan else { titelstap[id] = .mislukt(Titelmaker.waaromNiet); return }
        if case .voorstel(let t) = titelstap[id] { gehad[id, default: []].append(t) }
        titelstap[id] = .bezig; if !titelrij.contains(id) { titelrij.append(id) }
        if titelwerk == nil { titelwerk = Task { await werkTitelsAf() } }
    }
    private func werkTitelsAf() async {
        while let id = titelrij.first, let a = archief, !Task.isCancelled {
            titelrij.removeFirst()
            var uit: Titelstap
            do {
                let niet = gehad[id] ?? [], t = try await Titelmaker.bedenk(try await Task.detached { try a.titelstof(id) }.value, niet: niet)
                uit = .voorstel(t)
            } catch { uit = .mislukt("Een titel bedenken lukte niet.") }
            guard a === archief, !Task.isCancelled, let g = alle[id] else { continue }
            if case .voorstel(let t) = uit, g.eigen, Titelhulp.algemeen(g.titel), gehad[id] == nil {
                probeer { try a.hernoem(id, t); try a.orden() }; uit = .bedacht(oud: g.titel); ververs()
            }
            titelstap[id] = uit
        }
        if !Task.isCancelled { titelwerk = nil }
    }
    func neemTitel(_ id: String) { guard case .voorstel(let t) = titelstap[id], let g = alle[id] else { return }; probeer { try archief?.hernoem(id, t) }; titelstap[id] = .bedacht(oud: g.titel); ververs() }
    func zetTitelTerug(_ id: String) { guard case .bedacht(let oud) = titelstap[id], let g = alle[id] else { return }; gehad[id, default: []].append(g.titel); probeer { try archief?.hernoem(id, oud) }; titelstap[id] = .mislukt(""); ververs() }
    func geenTitel(_ id: String) { titelstap[id] = .mislukt("") }

    // MARK: Samenvatting en controlevragen

    /// Na een nieuw transcript: eerst een samenvatting, daarna de titel. Alles op deze Mac.
    private func werkNa() {
        guard let a = archief, samenwerk == nil else { return }
        guard Titelmaker.kan else { return }
        let rij = ((try? a.nogSamenTeVatten()) ?? []).filter { geenSamenvatting[$0] == nil }
        nogSamen = rij.count
        guard let id = rij.first else { titelsVanzelf(); return }
        vatSamen = id
        samenwerk = Task {
            var s: Samenvatting?, f = ""
            do { s = try await Titelmaker.vatSamen(try await Task.detached { try a.samenvatstof(id) }.value) } catch { f = (error as? Fout)?.localizedDescription ?? "Een samenvatting maken lukte niet." }
            guard a === archief, !Task.isCancelled else { return }
            if let s { probeer { try a.zetSamenvatting(id, s) } } else { geenSamenvatting[id] = f }
            samenwerk = nil; vatSamen = nil
            if gekozen == id { ververs() }
            titelsVanzelf(id); werkNa()
        }
    }
    func vatOpnieuwSamen(_ id: String) { geenSamenvatting[id] = nil; probeer { try archief?.zetSamenvatting(id, nil) }; ververs(); werkNa() }
    func mapvoorstellen(_ id: String) async -> [GesprekkenKit.Map] { guard let a = archief else { return [] }; return await Task.detached(priority: .userInitiated) { (try? a.mapvoorstellen(id)) ?? [] }.value }
    func nagekekenKlaar(_ id: String) { probeer { try archief?.zetControle([id], false) }; ververs() }
    private(set) var nakijken = 0

    // MARK: Claude

    private func openPoort() {
        poort = nil
        do {
            poort = try Claudepoort(contact: { [weak self] l in Task { @MainActor in self?.contact(l) } }) { [weak self] w, v in guard let self else { throw Fout("Manollo is net gesloten.") }; return try await self.voorClaude(w, v) }
        } catch { NSLog("Claudepoort: \(error.localizedDescription)") }
    }
    private func contact(_ l: [Claudecontact]?) {
        guard let l else { anderHulpprogramma = true; return }
        for k in Set(verbonden + l).map(\.klant) { laatstVerbonden[k.rawValue] = .now }
        verbonden = l; if !l.isEmpty { anderHulpprogramma = false }
        UserDefaults.standard.set(laatstVerbonden, forKey: "claudeContact")
    }
    /// Legt de lijn even neer. Elke Claude die echt verbonden is, meldt zich dan opnieuw.
    func controleerVerbinding() async {
        guard !verbindingBezig else { return }; verbindingBezig = true; anderHulpprogramma = false; verbonden = []; openPoort()
        for _ in 0..<15 { try? await Task.sleep(for: .milliseconds(200)) }
        verbindingBezig = false
    }
    var verbinding: Verbindingscontrole {
        var v = Verbindingscontrole(); v.stand = claude.stand; v.vastePlek = Verbindingscontrole.vast(Bundle.main.bundlePath); v.poort = poort != nil; v.nu = verbonden; v.ander = anderHulpprogramma
        v.aanwezig = Claudeapp.plek != nil; v.open = Claudeapp.open
        for (k, d) in laatstVerbonden { if let k = Claudecontact.Klant(rawValue: k) { v.laatst[k] = "\(dagnaam(d).lowercased()) om \(kloktijd(d))" } }
        return v
    }
    func zetClaude(_ c: Claudetoegang) { probeer { try archief?.zetClaude(c); claude = c; onthoudStand() } }
    func zetStand(_ s: Claudetoegang.Stand) { var c = claude; c.stand = s; zetClaude(c) }
    /// De stand staat ook buiten de kluis, zonder verdere gegevens. Zo komt er geen ontgrendelvenster als Claude toch niets mag. Wat echt mag, bepaalt de kluis.
    private func onthoudStand() { UserDefaults.standard.set(claude.stand.rawValue, forKey: "claudeStand") }
    private static let wil = ["zoek": "zoeken in je gesprekken", "lees": "een gesprek lezen", "acties": "je acties bekijken", "dictaten": "je dictaten lezen", "mappen": "je mappen bekijken", "map_maken": "een map maken", "map_hernoemen": "een map hernoemen", "indelen": "gesprekken in mappen zetten",
                              "titels_zetten": "een titel aanpassen", "sprekers_noemen": "een spreker een naam geven", "notule_zetten": "een notule toevoegen", "acties_toevoegen": "acties toevoegen", "acties_bijwerken": "acties bijwerken"]
    func voorClaude(_ w: String, _ v: Archief.Claudevraag) async throws -> String {
        if !isOpen { try await vraagOntgrendelen(w) }
        guard isOpen, let archief else { throw Fout("Manollo is op slot. Vraag de gebruiker om te ontgrendelen en probeer het dan opnieuw.") }
        laatst = Date()
        let t = try await Task.detached(priority: .userInitiated) { try archief.voorClaude(w, v) }.value
        if archief === self.archief {
            lezingen = archief.claudeLezingen; claude = archief.claude
            if Archief.wijzigt.contains(w) { naWijziging(archief) }
        }
        return t
    }
    private func vraagOntgrendelen(_ w: String) async throws {
        switch staat {
        case .open: return
        case .vergrendeld: if opentVanzelf { for _ in 0..<20 where !isOpen { await openVrij(); if !isOpen { try? await Task.sleep(for: .milliseconds(200)) } }; if isOpen { return } }
        case .geenKluis: throw Fout("Er is nog geen kluis. De gebruiker moet Manollo eerst instellen.")
        case .verhuist: throw Fout("Manollo verhuist nu naar een andere map. Probeer het straks opnieuw.")
        case .plekWeg, .kapot: throw Fout("De kluis is nu niet bereikbaar. Vraag de gebruiker om Manollo te openen.")
        }
        guard let wil = Self.wil[w] else { throw Fout("Onbekend: \(w)") }
        if let n = UserDefaults.standard.object(forKey: "claudeStand") as? Int, let s = Claudetoegang.Stand(rawValue: n), let nee = Archief.weigering(w, s) { throw Fout(nee) }
        guard Date() > nietVoor else { throw Fout("De gebruiker wil nu niet ontgrendelen. Vraag het niet opnieuw, tenzij de gebruiker erom vraagt.") }
        if claudeWacht == nil {
            ontgrendelfout = nil; claudeWacht = wil
            wachtEinde = Task { try? await Task.sleep(for: .seconds(150)); if !Task.isCancelled { vinger?.invalidate(); laatDoor(Fout("Er is niet ontgrendeld. Vraag de gebruiker om Manollo te ontgrendelen en probeer het dan opnieuw.")) } }
        }
        try await withCheckedThrowingContinuation { wachters[UUID()] = $0 }
    }
    func nietOntgrendelen() { nietVoor = Date().addingTimeInterval(60); vinger?.invalidate(); laatDoor(Fout("De gebruiker wil nu niet ontgrendelen. Vraag het niet opnieuw, tenzij de gebruiker erom vraagt.")) }
    /// Alle vragen die wachten gaan door, of krijgen te horen waarom niet.
    private func laatDoor(_ f: Fout?) {
        wachtEinde?.cancel(); wachtEinde = nil; claudeWacht = nil; if f == nil { nietVoor = .distantPast }
        let w = wachters.values; wachters = [:]
        for c in w { if let f { c.resume(throwing: f) } else { c.resume() } }
    }
    /// Claude of het terugdraaien veranderde iets. Een titelvoorstel van voor die tijd geldt dan niet meer.
    private func naWijziging(_ a: Archief) {
        let was = alle.mapValues(\.titel); reeksen = (try? a.claudeReeksen()) ?? []; ververs()
        for (id, g) in alle where was[id] != nil && was[id] != g.titel { titelstap[id] = .mislukt("") }
    }
    func wisNotule(_ id: String) { probeer { try archief?.wisNotule(id) }; ververs() }
    func draaiTerug(_ r: Claudereeks) -> String {
        guard let archief else { return "" }
        do {
            let u = try archief.draaiTerug(reeks: r.id); terug = nil; naWijziging(archief)
            return (u.terug == 1 ? "1 wijziging is teruggedraaid." : "\(u.terug) wijzigingen zijn teruggedraaid.") + (u.gebleven == 0 ? "" : u.gebleven == 1 ? " 1 is gebleven, omdat daar daarna nog iets aan is veranderd." : " \(u.gebleven) zijn gebleven, omdat daar daarna nog iets aan is veranderd.")
        } catch { return error.localizedDescription }
    }

    func hernoem(_ t: String) { guard let id = gekozen else { return }; probeer { try archief?.hernoem(id, t.components(separatedBy: .newlines).joined(separator: " ")) }; ververs() }
    /// Zonder naam komt terug wat Krisp ervan maakte.
    func noem(_ p: Persoon, _ n: String?) { probeer { try archief?.noem(p.sprekers, n) }; ververs() }
    func wijsToe(_ a: [Alinea], _ p: Persoon?) { probeer { try archief?.wijsToe(a.map(\.id), aan: p?.id) }; ververs(); luister() }
    func voorstel(_ p: Persoon) -> Stemvoorstel? { p.bekend ? nil : voorstellen[p.id] }
    /// De zekere voorstellen in dit gesprek.
    var herkend: [(Persoon, Stemvoorstel)] { (inhoud?.personen ?? []).compactMap { p in voorstel(p).flatMap { $0.zeker ? (p, $0) : nil } } }
    func neemOver() { let h = herkend; probeer { for (p, v) in h { try archief?.noem(p.sprekers, v.naam) } }; ververs() }
    func nietDeStem(_ p: Persoon, _ v: Stemvoorstel) { probeer { for s in p.sprekers { try archief?.nietDeStemVan(s, v.naam) } }; ververs() }
    func zetStemmen(_ aan: Bool) { luisteraar?.cancel(); luisteraar = nil; stemmenBezig = 0; probeer { try archief?.zetStemmen(aan) }; stemmenAan = aan; ververs(); luister() }

    /// Luistert op de achtergrond naar gesprekken waarvan de stemmen nog niet bekend zijn.
    private func luister() {
        guard let archief, stemmenAan, luisteraar == nil, let wacht = try? archief.zonderStem(), !wacht.isEmpty, let map = Bundle.main.resourceURL else { return }
        stemmenBezig = wacht.count
        luisteraar = Task.detached(priority: .utility) { [weak self] in
            var f: String?
            do {
                let h = try Stemherkenner(map: map)
                for (n, id) in wacht.enumerated() {
                    if Task.isCancelled { return }
                    try archief.luister(id, h) { Task.isCancelled }
                    await self?.beluisterd(archief, nog: wacht.count - n - 1)
                }
            } catch { f = error.localizedDescription }
            let f2 = f
            await self?.luisterenKlaar(archief, f2)
        }
    }
    private func beluisterd(_ a: Archief, nog: Int) { guard a === archief, stemmenAan else { return }; stemmenBezig = nog; if let v = try? a.stemvoorstellen() { voorstellen = v } }
    private func luisterenKlaar(_ a: Archief, _ f: String?) {
        guard a === archief, stemmenAan else { return }
        luisteraar = nil; stemmenBezig = 0
        if let f { if gemeld.insert(f).inserted { fout = "Stemmen herkennen lukt niet: \(f)" } } else { luister() }
    }

    // MARK: Uitschrijven op deze Mac

    func versies() -> [Uitschrift] { guard let archief, let id = gekozen else { return [] }; do { return try archief.uitschriften(id) } catch { fout = error.localizedDescription; return [] } }
    /// `opnieuw`: er is al een transcript en dat mag worden vervangen. De oude versie blijft bewaard.
    func schrijfUit(_ ids: [String], met modellen: [Spraakmodel], opnieuw: Bool = false) {
        guard let archief else { return }
        for i in ids { geenTranscript[i] = nil }
        schrijver.begin(archief, ids.flatMap { i in modellen.map { .init(gesprek: i, model: $0) } }) { [weak self] t, f in
            guard let self, archief === self.archief else { return }
            if let f { geenTranscript[t.gesprek] = f; return }
            if opnieuw || alle[t.gesprek]?.heeftTranscript == false {
                // Een nieuw transcript vraagt om een nieuwe samenvatting en om even nakijken.
                probeer { try archief.gebruik(t.gesprek, model: t.model.id); try archief.zetSamenvatting(t.gesprek, nil); try archief.zetControle([t.gesprek], true) }
                geenSamenvatting[t.gesprek] = nil; ververs(); luister(); werkNa()
            }
        }
    }
    func maakTranscript(_ id: String) { if let b = Spraakmodel.aanwezig.first { schrijfUit([id], met: [b], opnieuw: true) } }
    /// Het transcript van Krisp, als dat er is maar nu niet wordt gebruikt.
    var krispVersie: Uitschrift? { _ = inhoud; guard huidig?.heeftAudio == true else { return nil }; return versies().first { $0.model == Uitschrift.krisp && !$0.actief } }
    func gebruik(_ versie: Uitschrift) { guard let id = gekozen else { return }; probeer { try archief?.gebruik(id, model: versie.model) }; ververs(); luister() }

    func bekendeNamen() -> [String] { (try? archief?.bekendeNamen()) ?? [] }
    /// Naar het begin van de vorige of volgende beurt.
    func springBeurt(_ r: Int) {
        guard let b = inhoud?.beurten, !b.isEmpty else { return }
        if r > 0 { if let n = b.first(where: { $0.start > speler.tijd + 0.2 }) { speler.naar(n.start) } }
        else { speler.naar(b.last { $0.start < speler.tijd - 2 }?.start ?? 0) }
    }
    func verbeter(_ a: Alinea, _ t: String) { probeer { try archief?.verbeter(alinea: a.id, t) }; ververs(); leer(a.tekst, t) }

    // MARK: Dictaten en woordenlijst

    /// Haalt binnen wat klaarligt en haalt weg wat over de termijn is. Is de kluis op slot, dan alleen het laatste.
    func ruimDictaten() {
        opgeruimd = Date(); guard let plek else { return }
        guard let archief else { Dictaatbus.ruimOp(plek, dagen: dicteerder.dagen); return }
        archief.verwerkDictaten(dagen: dicteerder.dagen); herlaadDictaten()
    }
    private func herlaadDictaten() { probeer { dictaten = try archief?.dictaten() ?? [] }; dictaatkeuze.formIntersection(dictaten.map(\.id)) }
    func wis(dictaten s: Set<String>) {
        guard let archief, !s.isEmpty else { return }
        let weg = dictaten.filter { s.contains($0.id) }, na = dictaten.firstIndex { s.contains($0.id) }.flatMap { k in dictaten[k...].first { !s.contains($0.id) } ?? dictaten[..<k].last }
        probeer { try archief.wis(dictaten: Array(s)); bied(weg.count == 1 ? "1 dictaat verwijderd" : "\(weg.count) dictaten verwijderd") { [weak self] in try archief.zetTerug(dictaten: weg); self?.herlaadDictaten() } }
        herlaadDictaten(); dictaatkeuze = na.map { [$0.id] } ?? []
    }
    func verbeter(_ d: Dictaat, _ t: String) { probeer { try archief?.verbeter(dictaat: d.id, t) }; herlaadDictaten(); leer(d.tekst, t) }

    private func herlaadWoorden() {
        probeer { woorden = try archief?.woorden() ?? [] }
        // De kopie voor als de kluis op slot is. Lukt die niet, dan werkt de lijst alleen met een open kluis.
        guard let plek else { return }; let w = woorden
        do { try Woordkopie.schrijf(w, plek) } catch { NSLog("Woordkopie: \(error.localizedDescription)") }
    }
    func nieuwWoord() { woordkeuze = 0 }
    func zet(woord w: Woordregel) throws { guard let archief else { return }; let i = try archief.zet(w); herlaadWoorden(); woordkeuze = i }
    func wis(woord i: Int) { let weg = woorden.first { $0.id == i }; probeer { try archief?.wis(woord: i); if let archief, let weg { bied("\(weg.blok ? "Tekstblok" : "\u{201C}\(weg.woord)\u{201D}") verwijderd") { [weak self] in var w = weg; w.id = 0; try archief.zet(w); self?.herlaadWoorden() } } }; herlaadWoorden(); woordkeuze = nil }
    /// Neemt over uit Wispr Flow en vertelt wat er wel en niet meekwam.
    func neemOver(_ v: Wispr.Vondst, overleggen: Bool, dictaten: Bool, woorden: Bool) throws -> [(String, Bool)] {
        guard isOpen else { throw Fout("Ontgrendel Manollo eerst.") }
        var wel: [(String, Bool)] = [], niet: [(String, Bool)] = []
        func tel(_ aan: Bool, _ n: Int, _ een: String, _ meer: String, _ doe: () throws -> Int) rethrows {
            let naam = { (k: Int) in k == 1 ? "1 \(een)" : "\(k) \(meer)" }
            guard n > 0 else { return }; guard aan else { niet.append(("\(naam(n)) niet gekozen", false)); return }
            let erbij = try doe(); if erbij > 0 { wel.append(("\(naam(erbij)) overgenomen", true)) }; if n > erbij { niet.append(("\(naam(n - erbij)) had je al, of eerder verwijderd", false)) }
        }
        try tel(overleggen, v.overleggen.count, "overleg", "overleggen") { try importeur.leverIn(v.overleggen) }
        try tel(dictaten, v.dictaten.count, "dictaat", "dictaten") { try neemOver(dictaten: v.dictaten) }
        try tel(woorden, v.woorden.count, "woord of tekstblok", "woorden en tekstblokken") { try neemOver(woorden: v.woorden) }
        if overleggen, !v.overleggen.isEmpty { niet.append(("De transcripten van overleggen. Die bewaart Wispr Flow niet leesbaar; neem ze over met Plak overleg", false)) }
        return wel + niet + v.niet.map { ($0, false) }
    }
    func neemOver(woorden l: [Woordregel]) throws -> Int { guard let archief else { return 0 }; let voor = try archief.woorden().count; for w in l { try archief.zet(w) }; herlaadWoorden(); return woorden.count - voor }
    func neemOver(dictaten l: [Dictaat]) throws -> Int { guard let archief else { return 0 }; let n = try archief.voegToe(l); herlaadDictaten(); return n }

    func alledaags(_ t: String) -> Bool { let w = t.split(separator: " "); return !w.isEmpty && w.allSatisfy { Woordenboek.gewoon($0.lowercased()) } && t == t.lowercased() }
    /// Verbeterde je een woord, dan vraagt de app of het in de lijst moet.
    private func leer(_ oud: String, _ nieuw: String) {
        let l = Woordenlijst.voorstellen(oud: oud, nieuw: nieuw).filter { v in
            // Gewone taal verbeteren is geen reden voor de lijst, en wat er al in staat ook niet.
            !alledaags(v.woord) && !woorden.contains { $0.woord == v.woord && ($0.anders.contains(v.hoorde) || alledaags(v.hoorde)) }
        }
        func bladOpen() -> Bool { NSApp.windows.contains { $0.attachedSheet != nil } }
        guard !l.isEmpty, bladOpen() else { woordvragen = l; return }
        // Het bewerkvenster moet eerst weg zijn, anders komt de vraag niet in beeld.
        Task { for _ in 0..<30 where bladOpen() { try? await Task.sleep(for: .milliseconds(100)) }; if isOpen { woordvragen = l } }
    }
    func antwoord(_ v: Woordenlijst.Voorstel, ja: Bool, altijd: Bool = false) {
        woordvragen.removeAll { $0 == v }
        if ja { probeer { try archief?.zet(.init(woord: v.woord, anders: altijd || !alledaags(v.hoorde) ? [v.hoorde] : [])) }; herlaadWoorden() }
    }
    func zetKlaar(_ a: Actie) { probeer { try archief?.zetKlaar(a.id, !a.klaar) }; ververs() }
    func controle() -> [Controleregel] { (try? archief?.controle()) ?? [] }

    /// De echte lengte van nieuwe audio opmeten, voor de controle met Krisp.
    private func meetAudio() {
        guard let archief else { return }
        Task {
            for r in (try? archief.controle()) ?? [] where r.heeftAudio && r.audioDuur == nil {
                guard let a = try? archief.audio(r.id) else { continue }
                let bron = VersleuteldeBron(a.lezer, uti: a.uti)
                if let d = try? await bron.asset.load(.duration).seconds, d.isFinite { try? archief.zetAudioduur(r.id, d) }
            }
        }
    }

    // MARK: Exporteren

    private func bewaar(_ naam: String, _ soort: UTType, _ f: (URL) throws -> Void) {
        let p = NSSavePanel(); p.nameFieldStringValue = naam.replacingOccurrences(of: "/", with: "-"); p.allowedContentTypes = [soort]
        p.message = "Let op: buiten de kluis is dit bestand niet versleuteld."
        guard p.runModal() == .OK, let u = p.url else { return }
        probeer { try f(u) }
    }
    func exporteerTranscript() {
        guard let g = huidig, let archief else { return }
        bewaar(g.titel + ".txt", .plainText) { try Data(archief.transcriptTekst(g.id).utf8).write(to: $0) }
    }
    func exporteerAudio() {
        guard let g = huidig, let a = try? archief?.audio(g.id) else { return }
        let uti = a.uti ?? "public.audio"
        bewaar(g.titel + "." + AudioSoort.extensie(uti), UTType(uti) ?? .audio) { try a.lezer.exporteer($0) }
    }
}
