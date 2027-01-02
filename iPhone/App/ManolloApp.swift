import Inleveren
import SwiftUI

@main struct ManolloApp: App {
    @State private var voorraad: Voorraad
    @State private var opnemer: Opnemer
    @State private var verzender: Verzender
    @State private var lezen: Lezen
    @Environment(\.scenePhase) private var fase
    /// Net geopend of terug van weggeweest: dan vraagt hij één keer vanzelf om Face ID.
    @State private var terug = true
    init() {
        let v = Voorraad(), l = Lezen()
        #if DEBUG
        Proef.start(v)
        #endif
        _voorraad = State(initialValue: v); _opnemer = State(initialValue: Opnemer(v)); _verzender = State(initialValue: Verzender(v, l)); _lezen = State(initialValue: l); Voorraad.ruimTijdelijk()
    }
    var body: some Scene {
        WindowGroup {
            ZStack { if opnemer.loopt { Opnamescherm().transition(.opacity) } else { Begin().transition(.opacity) } }
                .animation(.easeOut(duration: 0.18), value: opnemer.loopt)
                .environment(voorraad).environment(opnemer).environment(verzender).environment(lezen).environment(\.locale, Locale(identifier: "nl_NL")).tint(Huis.inkt).foregroundStyle(Huis.inkt)
                // In het overzicht van open apps is niets te lezen.
                .overlay { if fase != .active, lezen.stand == .open, !opnemer.loopt { Huis.papier.ignoresSafeArea() } }
                .onChange(of: fase, initial: true) {
                    switch fase {
                    case .active: verzender.opVoorgrond(); if terug, !opnemer.loopt { terug = false; Task { await lezen.ontgrendel(); verzender.ga() } }
                    case .background: terug = true; lezen.opSlot(); verzender.opAchtergrond()
                    default: break
                    }
                }
                // Net gestopt: meteen overzetten.
                .onChange(of: opnemer.loopt) { if !opnemer.loopt { verzender.ga() } }
                .alert("Manollo", isPresented: .init(get: { opnemer.fout != nil }, set: { if !$0 { opnemer.fout = nil } })) { Button("Oké") {} } message: { Text(opnemer.fout ?? "") }
                .alert("De microfoon staat uit voor Manollo", isPresented: $opnemer.geenMicrofoon) {
                    Button("Open Instellingen") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }; Button("Niet nu", role: .cancel) {}
                } message: { Text("Zet Microfoon aan in Instellingen. Daarna kun je opnemen.") }
        }
    }
}

/// Alleen inkt en papier. Niets in deze app vraagt om aandacht.
enum Huis {
    static let papier = kleur(0xFFFFFF, 0x000000), inkt = kleur(0x2A2726, 0xE4E0DE), stil = kleur(0x716B68, 0x98918E), vlak = kleur(0xF5F3F2, 0x1B1A19), lijn = kleur(0xECE9E7, 0x262423)
    static func kleur(_ l: UInt32, _ d: UInt32) -> Color {
        func c(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? c(d) : c(l) })
    }
}
struct Rustig: ButtonStyle {
    var breed: CGFloat = 0
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.callout.weight(.medium)).padding(.horizontal, 22).frame(minWidth: breed, minHeight: 50).foregroundStyle(Huis.inkt).background(Huis.vlak, in: .capsule).contentShape(.capsule).opacity(c.isPressed ? 0.55 : 1)
    }
}

struct Begin: View {
    @Environment(Voorraad.self) private var v
    @Environment(Opnemer.self) private var o
    @Environment(Lezen.self) private var l
    @State private var koppelen = false
    @State private var zoekt = false
    /// Blijft staan terwijl de vraag wegvaagt, anders verspringt de tekst.
    @State private var wissen: [String] = []
    @State private var vraagtWissen = false
    @State private var alVerstuurd = false
    @State private var eenVoorEen = false
    @State private var bezig = false
    @State private var pakje: Pakje?
    var body: some View {
        @Bindable var l = l
        NavigationStack(path: $l.pad) {
            Group {
                switch l.stand {
                case .open: Gesprekken(zoekt: $zoekt, instellingen: { koppelen = true }) { wachtrij }
                case .slot, .opent: Slot { koppelen = true }
                default: opnames
                }
            }
            .safeAreaInset(edge: .bottom) {
                // Tijdens het typen gaat de ruimte naar wat je zoekt.
                if !zoekt { Group {
                    if v.mac == nil { Button("Koppel je Mac") { koppelen = true } }
                    else { Button { Task { await o.begin() } } label: { Label("Neem op", systemImage: "smallcircle.filled.circle") } }
                }.buttonStyle(Rustig()).padding(.vertical, 12).frame(maxWidth: .infinity).background { LinearGradient(colors: [Huis.papier.opacity(0), Huis.papier], startPoint: .top, endPoint: .center).ignoresSafeArea() } }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $koppelen) { Koppelen() }
            .navigationDestination(for: Lezen.Plek.self) { p in if l.stand == .open { Gesprekscherm(plek: p) } else { Slot { }.onAppear { if l.stand == .uit { l.pad = [] } } } }
        }
        .alert(vraag, isPresented: $vraagtWissen, presenting: wissen) { ids in
            Button("Bewaar", role: .cancel) {}
            Button("Wis", role: .destructive) { withAnimation { v.wis(ids) } }
        } message: { _ in Text(uitleg) }
        .sheet(item: $pakje) { p in
            Delen(bestanden: p.bestanden) { gelukt in if gelukt { withAnimation { v.markeer(p.ids) } }; pakje = nil; Voorraad.ruimTijdelijk() }.presentationDetents([.medium, .large]).ignoresSafeArea()
        }
    }
    /// Wat nog niet op de Mac staat.
    @ViewBuilder private var wachtrij: some View {
                if !v.wachtend.isEmpty {
                    Kop("Nog op je iPhone") { Voortgang() }
                    ForEach(v.wachtend) { s in
                        Rij(s: s).regel(lijn: s.id != v.wachtend.last?.id)
                            .swipeActions { Button("Wis", role: .destructive) { vraagWissen([s.id]) }; Button("AirDrop") { airDrop([s]) } }
                    }
                    Uitleg(koppel: { koppelen = true }, airDrop: { airDrop(v.wachtend) }, bezig: bezig).regel()
                }
    }
    private var opnames: some View {
            List {
                HStack {
                    Text("Opnames").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { koppelen = true } label: { Image(systemName: "slider.horizontal.3").font(.body).foregroundStyle(Huis.stil).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Instellingen").padding(.trailing, -11)
                }.regel()
                if v.mac?.geheim != nil { Leesvraagkaart().regel() }
                wachtrij
                if !v.opMac.isEmpty {
                    Kop("Op je Mac") { Button("Wis") { vraagWissen(v.opMac.map(\.id)) } }
                    ForEach(v.opMac) { s in
                        Rij(s: s).regel(lijn: s.id != v.opMac.last?.id).swipeActions { Button("Wis", role: .destructive) { vraagWissen([s.id]) } }
                    }
                    Text("Deze verdwijnen na een week vanzelf van je iPhone.").font(.subheadline).foregroundStyle(Huis.stil).padding(.top, 10).regel()
                }
                if v.stukken.isEmpty { Text(v.mac == nil ? "Koppel eerst je Mac. Daarna kun je opnemen." : "Nog geen opnames.").foregroundStyle(Huis.stil).padding(.top, 14).regel() }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1).contentMargins(.top, 8, for: .scrollContent)
            .background(Huis.papier)
    }
    private func vraagWissen(_ ids: [String]) { wissen = ids; eenVoorEen = ids.count == 1; alVerstuurd = ids.allSatisfy { i in v.opMac.contains { $0.id == i } }; vraagtWissen = true }
    private var vraag: String { eenVoorEen ? "Deze opname van je iPhone wissen?" : "Deze opnames van je iPhone wissen?" }
    private var uitleg: String { alVerstuurd ? (eenVoorEen ? "Hij staat veilig op je Mac." : "Ze staan veilig op je Mac.") : "Je Mac heeft deze opname nog niet bevestigd. Wissen is niet terug te draaien." }
    private func airDrop(_ l: [Stuk]) {
        bezig = true
        Task {
            do { pakje = Pakje(ids: l.map(\.id), bestanden: try await Task.detached { try Voorraad.pakIn(l) }.value) } catch { o.fout = error.localizedDescription }
            bezig = false
        }
    }
}
private struct Pakje: Identifiable { let id = UUID(), ids: [String], bestanden: [URL] }

/// Rechts naast het kopje: wat er nu gebeurt.
private struct Voortgang: View {
    @Environment(Verzender.self) private var z
    var body: some View {
        switch z.stand {
        case .zoekt: Text("Zoekt je Mac").foregroundStyle(Huis.stil).fontWeight(.regular)
        case .bezig(let d): Text("Gaat naar je Mac, \(Int(d * 100))%").foregroundStyle(Huis.stil).fontWeight(.regular).monospacedDigit()
        case .opnieuwKoppelen, .andereKluis, .geenToestemming: EmptyView()
        default: Button("Probeer nu") { z.opnieuw() }
        }
    }
}
/// Alleen als er iets in de weg zit.
private struct Uitleg: View {
    @Environment(Verzender.self) private var z
    let koppel: () -> Void, airDrop: () -> Void, bezig: Bool
    var body: some View {
        if let t = tekst {
            VStack(alignment: .leading, spacing: 0) {
                Text(t).foregroundStyle(Huis.stil)
                Group {
                    switch z.stand {
                    case .opnieuwKoppelen, .andereKluis: Button("Koppel je Mac") { koppel() }
                    case .geenToestemming: Button("Open Instellingen") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    default: Button(bezig ? "Even geduld" : "Gebruik AirDrop") { airDrop() }.disabled(bezig)
                    }
                }.buttonStyle(.plain).fontWeight(.medium).frame(minHeight: 44).contentShape(.rect)
            }.font(.subheadline).padding(.top, 12)
        }
    }
    private var tekst: String? {
        switch z.stand {
        case .rust, .zoekt, .bezig: nil
        case .nietGevonden: "Je Mac is nu niet bereikbaar. Opnames gaan vanzelf over zodra Manollo daar open is en je iPhone op hetzelfde netwerk zit."
        case .geenToestemming: "Manollo mag je Mac niet zoeken. Zet Lokaal netwerk aan bij Instellingen."
        case .opnieuwKoppelen: "Koppel je Mac één keer opnieuw. Daarna gaan opnames vanzelf over."
        case .andereKluis: "Deze opname hoort bij een andere kluis dan die op je Mac. Koppel opnieuw voor nieuwe opnames."
        case .vol: "Je Mac is bijna vol. Maak daar ruimte vrij, dan gaat het vanzelf verder."
        case .mislukt: "De opname kwam niet goed aan. Manollo probeert het opnieuw."
        }
    }
}

private struct Kop<K: View>: View {
    let t: String, k: K
    init(_ t: String, @ViewBuilder _ k: () -> K) { self.t = t; self.k = k() }
    var body: some View {
        HStack { Text(t).foregroundStyle(Huis.stil).accessibilityAddTraits(.isHeader); Spacer(); k.buttonStyle(.plain).fontWeight(.medium).frame(minHeight: 44).contentShape(.rect) }.frame(minHeight: 44).font(.subheadline).padding(.top, 10).regel()
    }
}
private struct Rij: View {
    let s: Stuk
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(s.titel.isEmpty ? "Gesprek aan tafel" : s.titel).lineLimit(2)
            Text("\(Tijd.wanneer(s.start)), \(Tijd.lang(s.duur))" + (s.klaar ? "" : ", niet netjes gestopt") + (s.opMac == nil && s.verstuurd != nil ? ", met AirDrop verstuurd" : "")).font(.subheadline).foregroundStyle(Huis.stil)
        }.frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).accessibilityElement(children: .combine)
    }
}
extension View {
    func regel(lijn: Bool = false) -> some View {
        listRowInsets(.init(top: 0, leading: 24, bottom: 0, trailing: 24)).listRowBackground(Huis.papier).listRowSeparator(.hidden)
            .overlay(alignment: .bottom) { if lijn { Huis.lijn.frame(height: 1) } }
    }
}

/// Alleen AirDrop telt; de rest van het deelvenster laten we zo leeg mogelijk.
struct Delen: UIViewControllerRepresentable {
    let bestanden: [URL], klaar: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let c = UIActivityViewController(activityItems: bestanden, applicationActivities: nil)
        c.excludedActivityTypes = [.mail, .message, .copyToPasteboard, .assignToContact, .print, .openInIBooks, .addToReadingList, .markupAsPDF, .postToFacebook, .postToTwitter, .collaborationInviteWithLink, .collaborationCopyLink, .sharePlay, .addToHomeScreen]
        c.completionWithItemsHandler = { _, gelukt, _, _ in klaar(gelukt) }
        return c
    }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}
