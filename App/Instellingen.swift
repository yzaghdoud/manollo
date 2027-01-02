import SwiftUI
import GesprekkenKit

enum Insteltab: String { case algemeen, opnemen, iphone, dicteren, importeren, kluis, claude }

/// Menuregel of knop die Instellingen op het goede tabblad opent.
struct NaarInstelling: View {
    @Environment(\.openSettings) private var open
    let naam: String, tab: Insteltab
    init(_ n: String, _ t: Insteltab) { naam = n; tab = t }
    var body: some View { Button(naam) { UserDefaults.standard.set(tab.rawValue, forKey: "insteltab"); NSApp.activate(); open() } }
}

struct Instellingen: View {
    @AppStorage("insteltab") private var tab = Insteltab.algemeen
    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Algemeen", systemImage: "gearshape", value: .algemeen) { Algemeen().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("Opnemen", systemImage: "mic", value: .opnemen) { Opneeminstelling().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("iPhone", systemImage: "iphone", value: .iphone) { Iphoneinstelling().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("Dicteren", systemImage: "text.cursor", value: .dicteren) { Dicteerinstelling().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("Importeren", systemImage: "square.and.arrow.down", value: .importeren) { Importinstelling().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("Kluis", systemImage: "lock", value: .kluis) { Kluisinstelling().scrollIndicators(.never).fixedSize(horizontal: false, vertical: true) }
            SwiftUI.Tab("Claude", systemImage: "text.bubble", value: .claude) { AlleenOpen { ClaudeInstelling() }.frame(height: 560) }
        }.frame(width: 560)
    }
}

/// Wat in de kluis zelf staat, is alleen te zien als die open is.
private struct AlleenOpen<I: View>: View {
    @Environment(Model.self) private var m
    @Environment(\.openWindow) private var open
    @ViewBuilder let inhoud: I
    var body: some View {
        if m.isOpen { inhoud } else {
            ContentUnavailableView { Label("Manollo is vergrendeld", systemImage: "lock.fill") } description: { Text("Ontgrendel Manollo om dit te bekijken.") } actions: { Button("Ontgrendel…") { NSApp.activate(); open(id: "hoofd") } }
        }
    }
}

// MARK: Algemeen

private struct Algemeen: View {
    @Environment(Model.self) private var m
    private var openUitleg: String {
        let u = m.openhouden.uren
        guard m.isOpen else { return "Ontgrendel Manollo om dit te wijzigen." }
        guard u > 0 else { return "Houd Manollo na het ontgrendelen 8 of 12 uur open." }
        return "Blijft na het ontgrendelen \(u) uur open, ook als je scherm op slot gaat of je Mac slaapt. Wie dan op je Mac kan, kan bij je gesprekken. Sluit je de app af, dan is je wachtwoord weer nodig." + (m.openTot.map { " Nu open tot \(kloktijd($0))." } ?? "")
    }
    @State private var inloggen = Opnemer.bijInloggen
    @State private var uitzetten = false
    var body: some View {
        @Bindable var m = m
        Form {
            Section {
                Toggle(isOn: .init(get: { inloggen }, set: { Opnemer.bijInloggen = $0; inloggen = Opnemer.bijInloggen })) { Text("Open bij inloggen"); Text("Manollo kan alleen opnemen als de app open is.") }
            }
            Section {
                Toggle(isOn: .init(get: { !m.vrij }, set: { aan in if aan { do { try m.zetWachtwoordAan() } catch { m.fout = error.localizedDescription } } else { uitzetten = true } })) {
                    Text("Vraag om wachtwoord")
                    Text(!m.isOpen ? "Ontgrendel Manollo om dit te wijzigen." : m.vrij ? "Staat uit. Manollo opent meteen en gaat niet op slot. Wie op je Mac kan, kan bij je gesprekken." : "Zet dit uit als je nooit een wachtwoord wilt invullen.")
                }.disabled(!m.isOpen || !Vrij.kan)
                if !m.vrij {
                Picker(selection: .init(get: { m.openhouden.uren }, set: { m.zetOpenUren($0) })) { Text("Uit").tag(0); Text("8 uur").tag(8); Text("12 uur").tag(12) } label: { Text("Geen wachtwoord nodig"); Text(openUitleg) }.disabled(!m.isOpen)
                Picker(selection: $m.slotNa) { ForEach([5, 15, 30, 60, 240], id: \.self) { n in Text(n < 60 ? "\(n) minuten" : n == 60 ? "1 uur" : "\(n / 60) uur").tag(n) } } label: { Text("Vergrendel na"); Text(m.openhouden.uren > 0 ? "Zo lang zonder gebruik. Geldt pas na die \(m.openhouden.uren) uur." : "Zo lang zonder gebruik. Gaat je scherm op slot of je Mac slapen, dan vergrendelt de app meteen.") }
                }
            }
            Section {
                Toggle(isOn: .init(get: { m.stemmenAan }, set: { m.zetStemmen($0) })) { Text("Stemmen herkennen"); Text(m.isOpen ? "Stelt een naam voor als je een stem eerder een naam gaf." : "Ontgrendel Manollo om dit te wijzigen.") }.disabled(!m.isOpen)
            }
        }.formStyle(.grouped).onAppear { inloggen = Opnemer.bijInloggen }.sheet(isPresented: $uitzetten) { WachtwoordUitBlad() }.onChange(of: m.isOpen) { if !m.isOpen { uitzetten = false } }
    }
}

// MARK: Opnemen

private struct Opneeminstelling: View {
    @Environment(Opnemer.self) private var o
    @State private var mics: [Kern.Mic] = []
    @State private var agenda = Agenda.aan
    var body: some View {
        @Bindable var o = o
        @Bindable var live = o.live
        Form {
            Section {
                Picker(selection: $o.bijGesprek) { ForEach(Opnemer.Bijgesprek.allCases, id: \.self) { Text($0.rawValue).tag($0) } } label: {
                    Text("Als er een gesprek begint")
                    Text(o.bijGesprek == .vanzelf ? "Begint en stopt met het gesprek in Teams, Zoom, Meet en andere belapps. Bij andere apps vraagt Manollo het eerst." : o.bijGesprek == .vraag ? "Je krijgt een vraag in beeld, die na 15 seconden weer weggaat." : "Je begint zelf met opnemen.")
                }
                ForEach(o.altijd.union(o.nooit).sorted(), id: \.self) { b in
                    Picker(Opnemer.naam(b), selection: .init(get: { o.altijd.contains(b) ? 1 : o.nooit.contains(b) ? 2 : 0 }, set: { v in o.zetAltijd(b, v == 1); o.zetNooit(b, v == 2) })) { Text("Zoals hierboven").tag(0); Text("Altijd opnemen").tag(1); Text("Nooit vragen").tag(2) }
                }
                Toggle(isOn: .init(get: { agenda }, set: { v in if v { Task { agenda = await Agenda.vraag() } } else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) } })) { Text("Titel uit je agenda"); Text("Neemt ook de genodigden over.") }
            }
            Section("Geluid") {
                Picker("Microfoon", selection: $o.vasteMic) {
                    Text("Zelfde als het gesprek").tag("")
                    ForEach(mics, id: \.uid) { Text($0.naam).tag($0.uid) }
                    if !o.vasteMic.isEmpty, !mics.contains(where: { $0.uid == o.vasteMic }) { Text("Niet aangesloten").tag(o.vasteMic) }
                }
                Toggle("Ruis bij mij weghalen", isOn: $o.keuze.ruis)
                Toggle("Ruis bij anderen weghalen", isOn: $o.keuze.ruisAnderen)
                Toggle(isOn: $o.keuze.echo) { Text("Echo weghalen"); Text("Haalt de anderen uit je microfoon als je luidsprekers gebruikt.") }
                if o.live.aanwezig { Toggle(isOn: $live.aan) { Text("Anderen horen je zonder ruis"); Text(o.live.fout ?? "Kies in Teams of Meet de microfoon Manollo.") } }
            }
        }.formStyle(.grouped).onAppear { mics = Kern.mics(); agenda = Agenda.aan }
    }
}

// MARK: Kluis

private struct Kluisinstelling: View {
    @Environment(Model.self) private var m
    @State private var wachtwoord = false
    @State private var nieuweCode = false
    @State private var code: String?
    @State private var ruimOp = false
    @State private var omvang: Int?
    @State private var fout: String?
    private struct Code: Identifiable { let id: String }
    private func gb(_ n: Int) -> String { n.formatted(.byteCount(style: .file).locale(Locale(identifier: "nl_NL"))) }
    var body: some View {
        Form {
            Section {
                LabeledContent { Button("Wijzig…") { wachtwoord = true } } label: { Text("Wachtwoord"); Text("Hiermee open je Manollo.") }
                LabeledContent { Button("Nieuwe code…") { nieuweCode = true } } label: { Text("Herstelcode"); Text("Voor als je je wachtwoord vergeet.") }
                Toggle(isOn: .init(get: { m.vingerAan }, set: { aan in doe { try m.zetVinger(aan) } })) {
                    Text("Open met Touch ID")
                    Text(Vinger.kan || m.vingerAan ? "Werkt met elke vinger die op deze Mac is ingesteld. Je wachtwoord blijft ook werken." : "Deze Mac heeft geen Touch ID, of er is nog geen vinger ingesteld.")
                }.toggleStyle(.switch).controlSize(.small).disabled(!Vinger.kan && !m.vingerAan)
            }.disabled(!m.isOpen)
            Section {
                LabeledContent {
                    Button("Andere map…") { verplaats() }.disabled(m.kanVerhuizen != nil)
                } label: {
                    Text("Map met je gesprekken")
                    Text(Bewaarplek.eigen ? m.plek?.map.path ?? "" : "In de app zelf, alleen op deze Mac").textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    if let n = m.kanVerhuizen { Text(n) } else if let omvang { Text(gb(omvang)) }
                }
                if Bewaarplek.eigen, m.oudeKopie == nil { LabeledContent("Terug naar de standaardplek") { Button("Zet terug…") { doe { try await m.verhuis(naar: nil) } }.disabled(m.kanVerhuizen != nil) } }
                if let p = m.plek { LabeledContent("Bekijken") { Button("Toon in Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.map]) } } }
            } footer: { Text("Alles in deze map is versleuteld. Kies geen map die met een clouddienst meegaat.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            if let o = m.oudeKopie {
                Section {
                    LabeledContent { Button("Verwijder…", role: .destructive) { ruimOp = true }.disabled(!m.isOpen) } label: { Text("Oude kopie staat er nog"); Text("De verhuizing is gelukt. Kijk eerst of al je gesprekken er zijn.") }
                    LabeledContent("Plek") { Button("Toon in Finder") { NSWorkspace.shared.activateFileViewerSelecting([o.map]) } }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: m.plek?.map) { guard let p = m.plek else { omvang = nil; return }; omvang = await Task.detached { Verhuizing.omvang(p) }.value }
        .sheet(isPresented: $wachtwoord) { WachtwoordBlad() }
        .sheet(item: .init(get: { code.map(Code.init) }, set: { _ in })) { HerstelcodeBlad(code: $0.id) { code = nil } }
        .onChange(of: m.isOpen) { if !m.isOpen { wachtwoord = false; code = nil } }
        .confirmationDialog("Een nieuwe herstelcode maken?", isPresented: $nieuweCode) { Button("Maak nieuwe code") { doe { code = try await m.nieuweHerstelcode() } } } message: { Text("Je oude code werkt daarna niet meer.") }
        .confirmationDialog("De oude kopie verwijderen?", isPresented: $ruimOp) { Button("Verwijder", role: .destructive) { doe { try m.ruimOudeKopieOp() } } } message: { Text("Je gesprekken staan op de nieuwe plek. De oude kopie is daarna niet terug te halen.") }
        .alert("Dat lukte niet", isPresented: .init(get: { fout != nil }, set: { if !$0 { fout = nil } })) { Button("Oké") {} } message: { Text(fout ?? "") }
    }
    private func doe(_ f: @escaping () async throws -> Void) { Task { do { try await f() } catch { fout = error.localizedDescription } } }
    private func verplaats() {
        do { if let u = try Bewaarplek.kies("Manollo maakt hier een eigen map en zet alles over.", knop: "Zet hier neer", vanaf: m.plek) { doe { try await m.verhuis(naar: u) } } } catch { self.fout = error.localizedDescription }
    }
}
