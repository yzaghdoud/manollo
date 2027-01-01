import SwiftUI
import GesprekkenKit

struct SlotVorm<Inhoud: View>: View {
    let titel: String, tekst: String?
    @ViewBuilder let inhoud: Inhoud
    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                .background { Stilte().frame(width: 3600, height: 180) }
            VStack(spacing: 6) {
                Text(titel).font(.title.weight(.semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let tekst { Text(tekst).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
            }
            inhoud
        }
        .frame(width: 320).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier).clipped()
    }
}

struct NieuweKluis: View {
    @Environment(Model.self) private var m
    @State private var een = ""
    @State private var twee = ""
    private var eigen: URL? { guard let p = m.plek?.map, p.lastPathComponent == Verhuizing.mapnaam else { return nil }; return p.deletingLastPathComponent() }
    private var ok: Bool { een.count >= Kluis.minimaleLengte && een == twee }
    var body: some View {
        SlotVorm(titel: "Maak je kluis", tekst: "Je gesprekken staan versleuteld op deze Mac. Zonder wachtwoord of herstelcode kan niemand erbij, ook jij niet.") {
            VStack(spacing: 10) {
                Wachtwoordveld(titel: "Wachtwoord, minstens \(Kluis.minimaleLengte) tekens", tekst: $een, direct: true)
                Wachtwoordveld(titel: "Nog een keer", tekst: $twee, klaar: maak)
                if !twee.isEmpty, een != twee { Text("De wachtwoorden zijn nog niet gelijk.").font(.callout).foregroundStyle(.secondary) }
            }
            HStack(spacing: 6) {
                Text("Bewaren in").foregroundStyle(.secondary); Text(eigen.map { $0.lastPathComponent } ?? "de app zelf").lineLimit(1).truncationMode(.middle).help(eigen?.path ?? "")
                Spacer()
                if eigen != nil { Button("Standaard") { m.kiesNieuwePlek(nil) }.buttonStyle(.plain).foregroundStyle(Huis.accent) }
                Button("Andere map…") { do { if let u = try Bewaarplek.kies("Kies waar je gesprekken komen te staan. Manollo maakt daar een eigen map.", knop: "Kies", vanaf: nil) { m.kiesNieuwePlek(u) } } catch { m.fout = error.localizedDescription } }.buttonStyle(.plain).foregroundStyle(Huis.accent)
            }.font(.callout)
            Button(action: maak) { Text(m.bezig ? "Kluis maken…" : "Kluis maken").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!ok || m.bezig)
        }
    }
    private func maak() { guard ok, !m.bezig else { return }; let w = een; een = ""; twee = ""; Task { await m.maakKluis(w) } }
}

struct Slot: View {
    @Environment(Model.self) private var m
    @State private var geheim = ""
    @State private var herstel = false
    var body: some View {
        SlotVorm(titel: "Manollo", tekst: herstel ? "Vul je herstelcode in. Daarna kies je een nieuw wachtwoord." : nil) {
            VStack(spacing: 12) {
                Wachtwoordveld(titel: herstel ? "GESPREKKEN-…" : "Wachtwoord", tekst: $geheim, code: herstel, direct: true, bezig: m.bezig, mis: m.misgelukt, open: open)
                // Vaste hoogte, zodat er niets verspringt als het wachtwoord niet klopt.
                Text(m.ontgrendelfout ?? " ").font(.callout).foregroundStyle(Huis.accent).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).opacity(m.ontgrendelfout == nil ? 0 : 1).accessibilityHidden(m.ontgrendelfout == nil)
            }
            VStack(spacing: 14) {
                if m.vingerAan, !herstel { Button { m.ontgrendelMetVinger() } label: { Label("Open met Touch ID", systemImage: "touchid") }.buttonStyle(Paneelknop()).disabled(m.bezig) }
                Button(herstel ? "Toch met wachtwoord" : "Wachtwoord vergeten?") { herstel.toggle(); geheim = ""; m.wisOntgrendelfout() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .onChange(of: geheim) { if !geheim.isEmpty { m.wisOntgrendelfout() } }
    }
    private func open() { guard !geheim.isEmpty, !m.bezig else { return }; let g = geheim; geheim = ""; Task { await m.ontgrendel(g, herstel: herstel, stil: true) } }
}

struct HerstelcodeBlad: View {
    let code: String, klaar: () -> Void
    @State private var bewaard = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bewaar je herstelcode").font(.title2.weight(.semibold))
            Text("Ben je je wachtwoord kwijt, dan is dit de enige manier om je gesprekken te openen. Bewaar hem buiten deze Mac. Deze code zie je maar één keer.").fixedSize(horizontal: false, vertical: true)
            Text(code).font(.system(.title3, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity).padding(16).background(Huis.vlak, in: .rect(cornerRadius: 10))
            HStack { Toggle("Ik heb de code bewaard", isOn: $bewaard); Spacer(); Button("Klaar", action: klaar).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!bewaard) }
        }.padding(26).frame(width: 520).interactiveDismissDisabled()
    }
}

/// Direct na de herstelcode hoeft het oude wachtwoord niet; verder altijd, zodat een ander achter je open Mac het niet kan veranderen.
struct WachtwoordBlad: View {
    @Environment(Model.self) private var m
    @Environment(\.dismiss) private var weg
    var metHuidig = true
    @State private var huidig = ""
    @State private var een = ""
    @State private var twee = ""
    @State private var fout: String?
    @State private var bezig = false
    private var ok: Bool { een.count >= Kluis.minimaleLengte && een == twee && (!metHuidig || !huidig.isEmpty) && !bezig }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(metHuidig ? "Wachtwoord wijzigen" : "Kies een nieuw wachtwoord").font(.title2.weight(.semibold))
            if metHuidig {
                VStack(alignment: .leading, spacing: 5) {
                    Wachtwoordveld(titel: "Huidig wachtwoord", tekst: $huidig, direct: true)
                    Text("Vergeten? Vul hier je herstelcode in.").font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Wachtwoordveld(titel: "Nieuw wachtwoord, minstens \(Kluis.minimaleLengte) tekens", tekst: $een, direct: !metHuidig)
                Wachtwoordveld(titel: "Nog een keer", tekst: $twee, klaar: wijzig)
                if !twee.isEmpty, een != twee { Text("De nieuwe wachtwoorden zijn nog niet gelijk.").font(.callout).foregroundStyle(.secondary) }
            }
            if let fout { Label(fout, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Annuleer", role: .cancel) { weg() }.keyboardShortcut(.cancelAction); Button(bezig ? "Wijzigen…" : "Wijzig", action: wijzig).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!ok) }
        }.padding(26).frame(width: 420)
    }
    private func wijzig() {
        guard ok else { return }; bezig = true; fout = nil
        Task { do { try await m.zetWachtwoord(een, huidig: metHuidig ? huidig : nil); weg() } catch { fout = error.localizedDescription }; bezig = false }
    }
}

/// Bevestigen met het wachtwoord, zodat een ander achter je open Mac dit niet kan uitzetten.
struct WachtwoordUitBlad: View {
    @Environment(Model.self) private var m
    @Environment(\.dismiss) private var weg
    @State private var geheim = ""
    @State private var fout: String?
    @State private var mis = 0
    @State private var bezig = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wachtwoord uitzetten").font(.title2.weight(.semibold))
            Text("Manollo opent daarna meteen en gaat niet meer op slot, tot je dit weer aanzet. Wie op je Mac kan, kan dan bij je gesprekken. Bewaar je wachtwoord wel: je hebt het nodig op een andere Mac.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Wachtwoordveld(titel: "Wachtwoord", tekst: $geheim, direct: true, bezig: bezig, mis: mis, klaar: zetUit)
            if let fout { Text(fout).font(.callout).foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Annuleer", role: .cancel) { weg() }.keyboardShortcut(.cancelAction); Button(bezig ? "Uitzetten…" : "Zet uit", action: zetUit).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(geheim.isEmpty || bezig) }
        }.padding(26).frame(width: 420)
    }
    private func zetUit() {
        guard !geheim.isEmpty, !bezig else { return }; bezig = true; fout = nil; let g = geheim; geheim = ""
        Task { do { try await m.zetWachtwoordUit(g); weg() } catch { fout = error.localizedDescription; mis += 1 }; bezig = false }
    }
}

/// De kluis staat op een plek die er nu niet is.
struct PlekWeg: View {
    @Environment(Model.self) private var m
    let pad: String
    var body: some View {
        SlotVorm(titel: "Je map is er even niet", tekst: "Je gesprekken staan in deze map. Sluit de schijf aan, dan gaat het vanzelf verder. Zolang de map er niet is, wordt er niets opgenomen.") {
            Text(pad).font(.callout.monospaced()).textSelection(.enabled).multilineTextAlignment(.center).padding(12).frame(maxWidth: .infinity).background(Huis.vlak, in: .rect(cornerRadius: 10))
            Button { do { if let u = try Bewaarplek.kies("Wijs de map aan waar je kluis nu staat.", knop: "Wijs aan", vanaf: nil) { try m.wijsAan(u) } } catch { m.fout = error.localizedDescription } } label: { Text("Map aanwijzen…").frame(maxWidth: .infinity) }.controlSize(.large)
        }
    }
}
struct Verhuist: View {
    let deel: Double
    var body: some View { SlotVorm(titel: "Je gesprekken verhuizen", tekst: "Elk bestand wordt na het kopiëren vergeleken. Laat de app open.") { ProgressView(value: deel).accessibilityLabel("Voortgang") } }
}
