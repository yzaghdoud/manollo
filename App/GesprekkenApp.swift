import SwiftUI
import GesprekkenKit

@main struct GesprekkenApp: App {
    @NSApplicationDelegateAdaptor(Afsluiter.self) private var afsluiter
    @State private var model = Model()
    @AppStorage("tijdlijnzoom") private var zoom = 1.0
    @AppStorage("sporen") private var sporen = true
    var body: some Scene {
        Window("Manollo", id: "hoofd") {
            Wortel().environment(model).environment(model.speler).environment(model.schrijver).environment(model.opnemer).environment(model.importeur).environment(model.dicteerder).onAppear { afsluiter.model = model }
                .frame(minWidth: 980, minHeight: 620)
                .tint(Huis.accent)
                .environment(\.locale, Locale(identifier: "nl_NL"))
                #if DEBUG
                .onAppear { Proef.start(model) }
                #endif
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                NaarInstelling("Importeren…", .importeren)
                Button("Voeg opname van iPhone toe…") { model.kiesOpname() }
                Divider()
                Button("Verwijder gesprek") { model.verwijder(Array(model.selectie)) }.keyboardShortcut(.delete).disabled(!model.isOpen || model.selectie.isEmpty || model.keuze == .gesprekken(.prullenbak))
                Divider()
                Button(model.huidig?.heeftTranscript == true ? "Maak transcript opnieuw" : "Maak transcript") { if let g = model.huidig { model.maakTranscript(g.id) } }.keyboardShortcut("t").disabled(model.huidig?.heeftAudio != true)
                Button("Stel een titel voor") { if let g = model.huidig { model.stelTitelVoor(g.id) } }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(model.huidig?.heeftTranscript != true)
                if let v = model.krispVersie { Button("Zet het transcript van Krisp terug") { model.gebruik(v) } }
                Button("Exporteer transcript…") { model.exporteerTranscript() }.keyboardShortcut("e").disabled(model.huidig?.heeftTranscript != true)
                Button("Exporteer audio…") { model.exporteerAudio() }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(model.huidig?.heeftAudio != true)
            }
            CommandMenu("Opnemen") {
                if model.opnemer.loopt {
                    Button(model.opnemer.pauze ? "Ga verder" : "Pauzeer opname") { model.opnemer.zetPauze(!model.opnemer.pauze) }.keyboardShortcut("r", modifiers: [.command, .shift])
                    Button("Stop en bewaar") { model.opnemer.stop() }.keyboardShortcut("r")
                } else {
                    Button("Neem online gesprek op") { model.opnemer.begin() }.keyboardShortcut("r")
                    Button("Neem gesprek aan tafel op") { model.opnemer.begin(tafel: true) }.keyboardShortcut("r", modifiers: [.command, .option])
                }
            }
            CommandMenu("Afspelen") {
                Button(model.speler.speelt ? "Pauzeer" : "Speel af") { model.speler.wissel() }.keyboardShortcut("p").disabled(!model.speler.klaar)
                Button("15 seconden terug") { model.speler.spring(-15) }.keyboardShortcut(.leftArrow, modifiers: [.command]).disabled(!model.speler.klaar)
                Button("15 seconden vooruit") { model.speler.spring(15) }.keyboardShortcut(.rightArrow, modifiers: [.command]).disabled(!model.speler.klaar)
                Divider()
                Button("Vorige beurt") { model.springBeurt(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(!model.speler.klaar)
                Button("Volgende beurt") { model.springBeurt(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(!model.speler.klaar)
                Divider()
                Toggle("Sprekers in de speler", isOn: $sporen.animation(Veer.rustig))
                Button("Tijdlijn inzoomen") { withAnimation(Veer.rustig) { zoom = Zoom.erin(zoom, kleinst: model.speler.kleinsteZoom) } }.keyboardShortcut("+").disabled(!model.speler.klaar || !sporen)
                Button("Tijdlijn uitzoomen") { withAnimation(Veer.rustig) { zoom = Zoom.uit(zoom, kleinst: model.speler.kleinsteZoom) } }.keyboardShortcut("-").disabled(!model.speler.klaar || !sporen)
                Button("Hele gesprek in beeld") { withAnimation(Veer.rustig) { zoom = model.speler.kleinsteZoom } }.keyboardShortcut("0").disabled(!model.speler.klaar || !sporen)
            }
            CommandMenu("Kluis") {
                Button("Vergrendel") { model.vergrendel() }.keyboardShortcut("l").disabled(!model.isOpen || model.vrij)
                Button("Controle van het archief…") { model.toonControle = true }.disabled(!model.isOpen)
                Divider()
                NaarInstelling("Wachtwoord en bewaarplek…", .kluis)
                Claudemenu(m: model)
            }
        }
        Settings { Instellingen().environment(model).environment(model.dicteerder).environment(model.opnemer).environment(model.importeur).environment(\.locale, Locale(identifier: "nl_NL")) }
        MenuBarExtra { Menubalk().environment(model.opnemer).environment(model.dicteerder).tint(Huis.accent).environment(\.locale, Locale(identifier: "nl_NL")) } label: { /* Altijd hetzelfde: aan het icoon mag niet te zien zijn dat er iets loopt. */ Image(systemName: "waveform").accessibilityLabel("Manollo") }
            .menuBarExtraStyle(.window)
    }
}

/// De spraakmotor moet zijn geheugen vrijgeven voordat de app stopt; anders eindigt afsluiten in een crash.
final class Afsluiter: NSObject, NSApplicationDelegate {
    var model: Model? { didSet { if let model, !wacht.isEmpty { let w = wacht; wacht = []; Task { @MainActor in model.ontvang(w) } } } }
    /// Het venster mag dicht; in de menubalk blijft de app op gesprekken letten.
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    /// Dubbelklik op een opname van de iPhone. Kan al binnenkomen voordat het venster er is.
    func application(_ a: NSApplication, open u: [URL]) {
        #if DEBUG
        Proef.gekregen = u
        #endif
        let o = u.filter { $0.pathExtension.lowercased() == Inlevering.extensie }; guard !o.isEmpty else { return }
        if let model { model.ontvang(o) } else { wacht += o }
    }
    private var wacht: [URL] = []
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        // Midden in een verhuizing eerst afmaken; dat duurt nooit lang en de voortgang staat in beeld.
        if case .verhuist = model?.staat { return .terminateCancel }
        model?.opnemer.stop(); model?.dicteerder.leegNu()
        guard let s = model?.schrijver, s.loopt else { return .terminateNow }
        Task { await s.stopEnWacht(); a.reply(toApplicationShouldTerminate: true) }
        // Hoe dan ook dicht: de Mac mag bij afsluiten nooit op deze app blijven wachten.
        let t = Timer(timeInterval: 8, repeats: false) { _ in MainActor.assumeIsolated { a.reply(toApplicationShouldTerminate: true) } }
        RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .modalPanel)
        return .terminateLater
    }
}

/// Kleuren van de app: wit papier, inkt, en het rood van een opnamelampje.
enum Huis {
    static let accent = Color(light: 0xC8401F, dark: 0xFF7A55)
    static let papier = Color(nsColor: .textBackgroundColor)
    static let vlak = Color.primary.opacity(0.06)
    /// Helder en goed uit elkaar te houden; de eerste twee zoals in Krisp.
    private static let stemmen: [Color] = [
        Color(light: 0x5E50F0, dark: 0x8A80FF), Color(light: 0xF2604F, dark: 0xFF7B6B), Color(light: 0x0E9AA7, dark: 0x40C8D4), Color(light: 0xEE8A12, dark: 0xFFA63D),
        Color(light: 0x2FA34F, dark: 0x4CD06F), Color(light: 0xDB3F8C, dark: 0xFF6FB3), Color(light: 0x1C86EE, dark: 0x4FA8FF), Color(light: 0x9A6B4B, dark: 0xC99A78),
        Color(light: 0xA04BD6, dark: 0xC98AF5), Color(light: 0xB89000, dark: 0xF0CC3A), Color(light: 0x6F7B8C, dark: 0xA3AFC0), Color(light: 0x7A9A1F, dark: 0xB5D64E)]
    private static let mapkleuren: [Color] = [
        Color(light: 0x2F6FDE, dark: 0x6AA5FF), Color(light: 0x0B8F84, dark: 0x3CC9BC), Color(light: 0xC27A00, dark: 0xF2B04A), Color(light: 0x7A56D6, dark: 0xAE93FF),
        Color(light: 0x3C8F3E, dark: 0x6FCF72), Color(light: 0xC23E7C, dark: 0xFF86B8), Color(light: 0x4E6A85, dark: 0x9DB8D2), Color(light: 0x94643C, dark: 0xD6A57C)]
    static func map(_ n: Int) -> Color { mapkleuren[n % mapkleuren.count] }
    static func stem(_ i: Int?) -> Color { i.map { stemmen[$0 % stemmen.count] } ?? .secondary }
}
extension Color {
    init(light: UInt32, dark: UInt32) {
        func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) })
    }
}

struct Wortel: View {
    @Environment(Model.self) private var m
    #if DEBUG
    @Environment(\.openSettings) private var instellingen
    #endif
    var body: some View {
        Group {
            switch m.staat {
            case .geenKluis: NieuweKluis()
            case .vergrendeld: if m.opentVanzelf { SlotVorm(titel: "Manollo", tekst: nil) { ProgressView().controlSize(.small) } } else { Slot() }
            case .open: Hoofd()
            case .plekWeg(let p): PlekWeg(pad: p)
            case .verhuist(let d): Verhuist(deel: d)
            case .kapot(let f): ContentUnavailableView("De kluis is niet bereikbaar", systemImage: "externaldrive.badge.xmark", description: Text(f))
            }
        }
        #if DEBUG
        .onAppear { Proef.instellingen = { instellingen() } }
        #endif
        .alert("Dat lukte niet", isPresented: .init(get: { m.fout != nil }, set: { if !$0 { m.fout = nil } })) { Button("Oké") {} } message: { Text(m.fout ?? "") }
        .alert(m.ontvangen?.kop ?? "", isPresented: .init(get: { m.ontvangen != nil }, set: { if !$0 { m.ontvangen = nil } })) { Button("Oké") {} } message: { Text(m.ontvangen?.tekst ?? "") }
        .sheet(item: .init(get: { m.herstelcode.map(Code.init) }, set: { _ in })) { HerstelcodeBlad(code: $0.id) { m.herstelcode = nil } }
    }
    private struct Code: Identifiable { let id: String }
}

/// Wat in deze versie zit. De versie om te delen neemt niet ongevraagd op.
enum Uitgave {
    #if DELEN
    static let vanzelf = false, familie = "app.gesprekken", geluid = "gesprekken"
    #else
    static let vanzelf = true, familie = "nl.voorbeeld.gesprekken", geluid = "nl.voorbeeld.gesprekken"
    #endif
}
