import SwiftUI
import GesprekkenKit

struct Hoofd: View {
    @Environment(Model.self) private var m
    var body: some View {
        @Bindable var m = m
        NavigationSplitView {
            Zijbalk().navigationSplitViewColumnWidth(min: 220, ideal: 262, max: 340)
        } content: {
            Midden().navigationSplitViewColumnWidth(min: 360, ideal: 420, max: 620)
        } detail: {
            if m.keuze == .dictaten {
                if let d = m.dictaten.first(where: { m.dictaatkeuze == [$0.id] }) { Dictaatdetail(d: d).id(d.id) }
                else { ContentUnavailableView(m.dictaatkeuze.count > 1 ? "\(m.dictaatkeuze.count) dictaten gekozen" : "Kies een dictaat", systemImage: "text.cursor").frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier) }
            } else if m.keuze == .woorden {
                if let w = m.woordkeuze == 0 ? Woordregel(woord: "") : m.woorden.first(where: { $0.id == m.woordkeuze }) { Woorddetail(w: w).id(w.id) }
                else { ContentUnavailableView("Kies een woord", systemImage: "character.book.closed").frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier) }
            }
            else if let g = m.huidig, let i = m.inhoud { Detail(g: g, i: i).id(g.id) }
            else if m.selectie.count > 1 { Meerdere(ids: Array(m.selectie)) }
            else { ContentUnavailableView("Kies een gesprek", systemImage: "bubble.left.and.bubble.right").frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier) }
        }
        .searchable(text: $m.zoektekst, placement: .sidebar, prompt: m.keuze == .dictaten ? "Zoek in dictaten" : m.keuze == .woorden ? "Zoek in de woordenlijst" : "Zoek in gesprekken")
        .modifier(Woordvraag())
        .sheet(isPresented: $m.toonControle) { ControleBlad() }
        .sheet(isPresented: $m.toonWachtwoord) { WachtwoordBlad(metHuidig: false) }
    }
}

/// Rechts, als er meer dan één gesprek is gekozen. Wat je ermee kunt staat onder de lijst.
private struct Meerdere: View {
    @Environment(Model.self) private var m
    let ids: [String]
    private var duur: TimeInterval { ids.compactMap { m.alle[$0]?.duur }.reduce(0, +) }
    var body: some View {
        VStack(spacing: 4) {
            Text("\(ids.count) gesprekken").font(.title.weight(.bold)).contentTransition(.numericText())
            Text("Samen \(Tijd.duur(duur))").foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier).animation(Veer.vlot, value: ids.count)
    }
}

/// Zweeft onder de lijst zolang je kiest, zoals in Foto's en Herinneringen.
private struct Kiesbalk: View {
    @Environment(Model.self) private var m
    let bak: Bool, wis: ([String]) -> Void
    private var ids: [String] { Array(m.selectie) }
    var body: some View {
        HStack(spacing: 4) {
            Button { m.klaarMetKiezen() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)) }
                .buttonStyle(Tik()).keyboardShortcut(.cancelAction).help("Stop met kiezen").accessibilityLabel("Stop met kiezen")
            Text("\(m.selectie.count) gekozen").fontWeight(.semibold).monospacedDigit().contentTransition(.numericText()).fixedSize()
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) { knoppen.labelStyle(.titleAndIcon); knoppen.labelStyle(.iconOnly) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6).glassEffect(.regular, in: .capsule).padding(12)
        .animation(Veer.vlot, value: m.selectie.count)
    }
    private var knoppen: some View {
        HStack(spacing: 2) {
            if bak {
                Button("Zet terug", systemImage: "arrow.uturn.backward") { m.zetTerug(ids) }.help("Zet terug")
                Button("Verwijder", systemImage: "trash") { wis(ids) }.help("Verwijder definitief")
            } else {
                VerplaatsMenu(ids: ids, naam: "Verplaats").menuStyle(.button).menuIndicator(.hidden).help("Verplaats naar een map")
                Button("Verwijder", systemImage: "trash") { m.verwijder(ids) }.help("Naar de prullenbak")
            }
        }.buttonStyle(Balkknop()).fixedSize()
    }
}
private struct Balkknop: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Vorm(c: c) }
    private struct Vorm: View {
        let c: Configuration
        @State private var erop = false
        var body: some View {
            c.label.fontWeight(.medium).padding(.horizontal, 7).frame(minWidth: 32, minHeight: 32).contentShape(.capsule)
                .background(.primary.opacity(c.isPressed ? 0.13 : erop ? 0.07 : 0), in: .capsule).onHover { erop = $0 }
        }
    }
}

/// Alle mappen, plus een nieuwe maken of uit de map halen.
struct VerplaatsMenu: View {
    @Environment(Model.self) private var m
    let ids: [String]
    var naam = "Verplaats naar"
    @State private var nieuw = false
    var body: some View {
        Menu(naam, systemImage: "folder") { VerplaatsKeuzes(ids: ids) { nieuw = true } }
            .modifier(MapNaam(titel: "Nieuwe map", open: $nieuw, begin: "") { m.nieuweMap($0, met: ids) })
    }
}
struct VerplaatsKeuzes: View {
    @Environment(Model.self) private var m
    let ids: [String], nieuw: () -> Void
    var body: some View {
        ForEach(m.mappen) { f in Button(f.naam) { m.verplaats(ids, naar: f.id) } }
        if !m.mappen.isEmpty { Divider() }
        Button("Nieuwe map…", action: nieuw)
        Button("Uit de map halen") { m.verplaats(ids, naar: nil) }
    }
}
/// Vraagt om de naam van een map.
struct MapNaam: ViewModifier {
    let titel: String
    @Binding var open: Bool
    let begin: String, klaar: (String) -> Void
    @State private var naam = ""
    func body(content: Content) -> some View {
        content.onChange(of: open) { _, o in if o { naam = begin } }
            .alert(titel, isPresented: $open) {
                TextField("Naam van de map", text: $naam)
                Button("Bewaar") { klaar(naam) }.disabled(naam.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Annuleer", role: .cancel) {}
            }
    }
}
private struct MapRij: View {
    @Environment(Model.self) private var m
    let f: GesprekkenKit.Map
    var inGroep = false
    @State private var boven = false
    @State private var hernoem = false
    @State private var weg = false
    var body: some View {
        Zijrij(naam: inGroep ? f.kort : f.naam, teken: "folder.fill", kleur: m.mapkleur(f.naam), aantal: f.aantal).help(f.naam).fontWeight(boven ? .semibold : .regular)
            .dropDestination(for: String.self) { t, _ in m.verplaats(t.flatMap { $0.components(separatedBy: "\n") }.filter { m.alle[$0] != nil }, naar: f.id); return true } isTargeted: { boven = $0 }
            .contextMenu { Button("Wijzig naam…") { hernoem = true }; Button("Verwijder map…", role: .destructive) { weg = true } }
            .modifier(MapNaam(titel: "Naam van de map", open: $hernoem, begin: f.naam) { m.hernoemMap(f.id, $0) })
            .confirmationDialog("Map \(f.naam) verwijderen?", isPresented: $weg) { Button("Verwijder map", role: .destructive) { m.verwijderMap(f.id) } } message: { Text("De gesprekken zelf blijven en staan daarna zonder map.") }
    }
}

/// Eén regel in de zijbalk. Alle tekens staan even breed, zodat de namen onder elkaar beginnen.
private struct Zijrij: View {
    let naam: String, teken: String
    var kleur: Color = .secondary
    var aantal = 0
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: teken).font(.system(size: 13, weight: .medium)).foregroundStyle(kleur).frame(width: 20)
            Text(naam).lineLimit(1)
            Spacer(minLength: 6)
            if aantal > 0 { Text("\(aantal)").font(.callout).monospacedDigit().foregroundStyle(.secondary) }
        }.padding(.vertical, 1)
    }
}
private struct Groeprij: View {
    @Environment(Model.self) private var m
    let naam: String, aantal: Int
    @Binding var open: Bool
    var body: some View {
        HStack(spacing: 2) {
            Zijrij(naam: naam, teken: "folder.fill", kleur: m.mapkleur(naam + GesprekkenKit.Map.scheiding), aantal: open ? 0 : aantal)
            Button { open.toggle() } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 18, height: 20).contentShape(.rect) }
                .buttonStyle(.plain).help(open ? "Klap \(naam) in" : "Klap \(naam) uit").accessibilityLabel(open ? "Klap \(naam) in" : "Klap \(naam) uit")
        }
    }
}
/// Kop van een deel dat open en dicht kan.
private struct Zijkop<K: View>: View {
    let naam: String
    @Binding var open: Bool
    @ViewBuilder var knop: K
    var body: some View {
        HStack(spacing: 4) {
            Button { withAnimation(Veer.vlot) { open.toggle() } } label: {
                HStack(spacing: 5) { Text(naam).font(.callout.weight(.semibold)); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)); Spacer(minLength: 0) }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("\(naam), \(open ? "open" : "dicht")")
            knop
        }.foregroundStyle(.secondary)
    }
}

private struct Zijbalk: View {
    @Environment(Model.self) private var m
    @State private var nieuweMap = false
    @AppStorage("mappenOpen") private var mappenOpen = true
    @AppStorage("tagsOpen") private var tagsOpen = false
    /// Groepen die dicht zijn, gescheiden door een regeleinde.
    @AppStorage("groepenDicht") private var dicht = ""

    /// Eén element per regel: anders raakt de lijst kwijt welke regel bij welke keuze hoort.
    private struct Regel: Identifiable { let id: Keuze, map: GesprekkenKit.Map?, groep: String?, aantal: Int }
    /// Mappen met hetzelfde begin horen bij elkaar, zoals "Provincie · TS-NRD" en "Provincie · Programma".
    private var regels: [Regel] {
        let g = Dictionary(grouping: m.mappen.filter { $0.groep != nil }) { $0.groep! }.filter { $0.value.count > 1 }
        var gehad = Set<String>(), uit: [Regel] = []
        for f in m.mappen {
            guard let n = f.groep, let l = g[n] else { uit.append(.init(id: .gesprekken(.map(f.id)), map: f, groep: nil, aantal: f.aantal)); continue }
            guard gehad.insert(n).inserted else { continue }
            uit.append(.init(id: .gesprekken(.groep(n)), map: nil, groep: n, aantal: l.reduce(0) { $0 + $1.aantal }))
            if isOpen(n).wrappedValue { uit += l.map { .init(id: .gesprekken(.map($0.id)), map: $0, groep: n, aantal: $0.aantal) } }
        }
        return uit
    }
    private func isOpen(_ n: String) -> Binding<Bool> {
        .init(get: { !dicht.components(separatedBy: "\n").contains(n) }, set: { o in var d = dicht.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != n }; if !o { d.append(n) }; withAnimation(Veer.vlot) { dicht = d.joined(separator: "\n") } })
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: .init(get: { m.keuze as Keuze? }, set: { if let k = $0 { m.zoektekst = ""; m.keuze = k } })) {
                Group {
                    Zijrij(naam: "Alle gesprekken", teken: "bubble.left.and.bubble.right.fill", kleur: Huis.accent, aantal: m.alle.count).rustig(m.keuze == .gesprekken(.alles)).tag(Keuze.gesprekken(.alles))
                    if m.nakijken > 0 || m.keuze == .gesprekken(.controle) { Zijrij(naam: "Nakijken", teken: "questionmark.bubble.fill", kleur: Huis.accent, aantal: m.nakijken).rustig(m.keuze == .gesprekken(.controle)).tag(Keuze.gesprekken(.controle)) }
                    if m.nieuw > 0 { Zijrij(naam: "Nieuw binnen", teken: "tray.full.fill", kleur: Huis.accent, aantal: m.nieuw).rustig(m.keuze == .gesprekken(.nieuw)).tag(Keuze.gesprekken(.nieuw)) }
                    Zijrij(naam: "Acties", teken: "checkmark.circle.fill", kleur: Huis.accent, aantal: m.acties.filter { !$0.klaar }.count).rustig(m.keuze == .acties).tag(Keuze.acties)
                }
                Section {
                    Zijrij(naam: "Dictaten", teken: "text.cursor", kleur: Huis.accent, aantal: m.dictaten.count).rustig(m.keuze == .dictaten).tag(Keuze.dictaten)
                    Zijrij(naam: "Woordenlijst", teken: "character.book.closed.fill", kleur: Huis.accent, aantal: m.woorden.count).rustig(m.keuze == .woorden).tag(Keuze.woorden)
                }
                Section {
                    if mappenOpen {
                        ForEach(regels) { r in
                            Group {
                                if let f = r.map { MapRij(f: f, inGroep: r.groep != nil).padding(.leading, r.groep == nil ? 0 : 14) }
                                else if let n = r.groep { Groeprij(naam: n, aantal: r.aantal, open: isOpen(n)) }
                            }.rustig(m.keuze == r.id).tag(r.id)
                        }
                        if m.zonderMap > 0 { Zijrij(naam: "Zonder map", teken: "tray.fill", aantal: m.zonderMap).rustig(m.keuze == .gesprekken(.zonderMap)).tag(Keuze.gesprekken(.zonderMap)) }
                    }
                } header: {
                    Zijkop(naam: "Mappen", open: $mappenOpen) { Button { nieuweMap = true } label: { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 20).contentShape(.rect) }.buttonStyle(.plain).help("Nieuwe map").accessibilityLabel("Nieuwe map") }
                }
                if !m.tags.isEmpty {
                    Section {
                        if tagsOpen { ForEach(m.tags) { Zijrij(naam: $0.naam, teken: "number", aantal: $0.aantal).rustig(m.keuze == .gesprekken(.tag($0.naam))).tag(Keuze.gesprekken(.tag($0.naam))) } }
                    } header: { Zijkop(naam: "Tags", open: $tagsOpen) { EmptyView() } }
                }
                if m.inPrullenbak > 0 || m.keuze == .gesprekken(.prullenbak) { Section { Zijrij(naam: "Prullenbak", teken: "trash.fill", aantal: m.inPrullenbak).rustig(m.keuze == .gesprekken(.prullenbak)).tag(Keuze.gesprekken(.prullenbak)) } }
            }
            .background(RustigeLijst())
            .modifier(MapNaam(titel: "Nieuwe map", open: $nieuweMap, begin: "") { m.nieuweMap($0, met: []) })
            Voet()
        }
    }
}

/// Onder de zijbalk, met een eigen plek: de lijst loopt er niet onderdoor.
private struct Voet: View {
    @Environment(Model.self) private var m
    @Environment(\.openSettings) private var instellingen
    private var mis: String? { m.opnemer.fout ?? Online.allCases.compactMap { m.importeur.ronde[$0]?.fout }.first }
    private var bezig: String? {
        if let b = m.importeur.bezig { return "\(b.naam): \(m.importeur.stap.prefix(1).lowercased() + m.importeur.stap.dropFirst())" }
        if m.nogBinnen > 0 { return m.nogBinnen == 1 ? "Nog 1 gesprek controleren" : "Nog \(m.nogBinnen) gesprekken controleren" }
        if m.schrijver.nu != nil { return "Transcript maken, \(Int(m.schrijver.deel * 100))%" }
        if m.vatSamen != nil { return m.nogSamen > 1 ? "Samenvatten, nog \(m.nogSamen)" : "Samenvatting maken" }
        if m.stemmenBezig > 0 { return "Stemmen vergelijken, nog \(m.stemmenBezig)" }
        return nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let mis { Label(mis, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) }
            else if let bezig { HStack(spacing: 8) { ProgressView().controlSize(.mini); Text(bezig).monospacedDigit().lineLimit(1) }.font(.callout).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                // De knop ziet er altijd hetzelfde uit, ook tijdens een opname.
                Menu {
                    if m.opnemer.loopt { Button("Stop en bewaar") { m.opnemer.stop() }; Button(m.opnemer.pauze ? "Ga verder" : "Pauzeer") { m.opnemer.zetPauze(!m.opnemer.pauze) } }
                    else { Button("Online gesprek", systemImage: "video.fill") { m.opnemer.begin() }; Button("Gesprek aan tafel", systemImage: "person.2.fill") { m.opnemer.begin(tafel: true) } }
                } label: { Label("Neem op", systemImage: "mic.fill").fontWeight(.medium).frame(maxWidth: .infinity) }
                    .menuStyle(.button).buttonStyle(Paneelknop(hoofd: true)).menuIndicator(.hidden)
                Button { NSApp.activate(); instellingen() } label: { Image(systemName: "gearshape.fill").font(.system(size: 12)).frame(width: 8) }.buttonStyle(Paneelknop()).help("Instellingen").accessibilityLabel("Instellingen")
                if !m.vrij { Button { m.vergrendel() } label: { Image(systemName: "lock.fill").font(.system(size: 12)).frame(width: 6) }.buttonStyle(Paneelknop()).help("Vergrendel").accessibilityLabel("Vergrendel") }
            }
        }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14).animation(Veer.vlot, value: bezig == nil)
    }
}

/// Een rustig grijs vlak in plaats van een felle balk achter wat is gekozen.
extension View {
    func rustig(_ gekozen: Bool, rand: CGFloat = 8) -> some View {
        listRowBackground(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(gekozen ? 0.11 : 0)).padding(.horizontal, rand))
    }
}
/// Zet de felle selectiekleur van macOS in deze lijst uit; kiezen met muis en toetsenbord blijft gewoon werken.
struct RustigeLijst: NSViewRepresentable {
    final class Oog: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); zet() }
        func zet() { DispatchQueue.main.async { [weak self] in
            var v: NSView? = self
            while let x = v?.superview { if let t = Self.tabel(x) { if t.selectionHighlightStyle != .none { t.selectionHighlightStyle = .none }; return }; v = x }
        } }
        private static func tabel(_ v: NSView) -> NSTableView? { if let t = v as? NSTableView { return t }; for s in v.subviews { if let t = tabel(s) { return t } }; return nil }
    }
    func makeNSView(context: Context) -> Oog { Oog() }
    func updateNSView(_ v: Oog, context: Context) { v.zet() }
}

private struct Midden: View {
    @Environment(Model.self) private var m
    var body: some View {
        Group {
            if m.keuze == .dictaten { Dictatenlijst() } else if m.keuze == .woorden { Woordenscherm() }
            else if m.zoektekst.count > 1 { Zoeklijst() }
            else if m.keuze == .acties { Actielijst() }
            else { Gesprekslijst() }
        }
        .safeAreaInset(edge: .bottom) {
            if let t = m.terug {
                HStack { Text(t.tekst).lineLimit(1); Spacer(); Button("Ongedaan maken") { m.maakOngedaan() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Huis.accent) }
                    .padding(.horizontal, 16).padding(.vertical, 10).glassEffect(.regular, in: .capsule).padding(12).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Veer.rustig, value: m.terug?.tekst)
        .navigationTitle(titel)
    }
    private var titel: String {
        if m.keuze == .dictaten { return "Dictaten" }; if m.keuze == .woorden { return "Woordenlijst" }
        if m.zoektekst.count > 1 { return "Zoeken" }
        switch m.keuze {
        case .acties: return "Acties"
        case .dictaten, .woorden: return ""
        case .gesprekken(.alles): return "Alle gesprekken"
        case .gesprekken(.zonderMap): return "Zonder map"
        case .gesprekken(.nieuw): return "Nieuw binnen"
        case .gesprekken(.controle): return "Nakijken"
        case .gesprekken(.prullenbak): return "Prullenbak"
        case .gesprekken(.tag(let t)): return t
        case .gesprekken(.groep(let n)): return n
        case .gesprekken(.map(let i)): return m.mappen.first { $0.id == i }?.naam ?? "Map"
        }
    }
}

func dagnaam(_ d: Date) -> String {
    let c = Calendar.current
    if c.isDateInToday(d) { return "Vandaag" }
    if c.isDateInYesterday(d) { return "Gisteren" }
    let s = Date.FormatStyle(locale: Locale(identifier: "nl_NL")).weekday(.wide).day().month(.wide)
    let dichtbij = abs(d.timeIntervalSinceNow) < 180 * 86400
    return d.formatted(dichtbij ? s : s.year()).prefix(1).uppercased() + d.formatted(dichtbij ? s : s.year()).dropFirst()
}
func kloktijd(_ d: Date) -> String { d.formatted(Date.FormatStyle(locale: Locale(identifier: "nl_NL")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }

private struct Gesprekslijst: View {
    @Environment(Model.self) private var m
    /// Vandaag en gisteren apart, daarna per maand. De dag zelf staat op de regel.
    private var tijdvakken: [(String, [Gesprek])] {
        let c = Calendar.current; var uit: [(String, [Gesprek])] = []
        for g in m.lijst.sorted(by: { $0.start > $1.start }) {
            let f = Date.FormatStyle(locale: Locale(identifier: "nl_NL")).month(.wide), n: String
            if c.isDateInToday(g.start) || c.isDateInYesterday(g.start) { n = dagnaam(g.start) } else {
                let t = g.start.formatted(c.isDate(g.start, equalTo: .now, toGranularity: .year) ? f : f.year()); n = t.prefix(1).uppercased() + t.dropFirst()
            }
            if uit.last?.0 == n { uit[uit.count - 1].1.append(g) } else { uit.append((n, [g])) }
        }
        return uit
    }
    var body: some View {
        @Bindable var m = m
        let bak = m.keuze == .gesprekken(.prullenbak), nieuw = m.keuze == .gesprekken(.nieuw)
        if m.lijst.isEmpty {
            if bak { ContentUnavailableView("De prullenbak is leeg", systemImage: "trash") }
            else if m.alle.isEmpty { ContentUnavailableView { Label("Nog geen gesprekken", systemImage: "tray") } description: { Text("Neem je eerste gesprek op, of haal je gesprekken op uit Krisp, Granola of Wispr Flow.") } actions: { HStack { Button("Neem op") { m.opnemer.begin() }; NaarInstelling("Importeren…", .importeren) } } }
            else { ContentUnavailableView { Label("Hier staat nog niets", systemImage: "folder") } description: { Text("Sleep gesprekken naar een map, of klik er met rechts op en kies Verplaats naar.") } }
        } else {
            List(selection: keus) {
                // Wat aandacht vraagt staat bij de nieuwe gesprekken bovenaan.
                let op = nieuw ? m.lijst.filter { !$0.aandacht.isEmpty } : []
                if !op.isEmpty { Section { ForEach(op) { rij($0, nieuw, op) } } header: { Tijdkop(naam: "Even nakijken") } }
                ForEach(tijdvakken, id: \.0) { d, g in
                    let r = op.isEmpty ? g : g.filter(\.aandacht.isEmpty)
                    if !r.isEmpty { Section { ForEach(r) { rij($0, nieuw, r) } } header: { Tijdkop(naam: d) } }
                }
            }
            .listStyle(.inset).background(RustigeLijst())
            .contextMenu(forSelectionType: String.self) { s in
                let ids = Array(s)
                if ids.isEmpty { EmptyView() }
                else if bak { Button("Zet terug") { m.zetTerug(ids) }; Button("Verwijder definitief…", role: .destructive) { wis = ids } }
                else {
                    Menu("Verplaats naar") { VerplaatsKeuzes(ids: ids) { voorMap = ids; nieuweMap = true } }
                    if ids.contains(where: { m.alle[$0]?.nieuw == true }) { Button("Markeer als gezien") { m.nagekeken(ids) } }
                    Divider()
                    Button("Verwijder", role: .destructive) { m.verwijder(ids) }
                }
            }
            .onDeleteCommand { if bak { wis = Array(m.selectie) } else { m.verwijder(Array(m.selectie)) } }
            .modifier(MapNaam(titel: "Nieuwe map", open: $nieuweMap, begin: "") { m.nieuweMap($0, met: voorMap) })
            .safeAreaInset(edge: .top, spacing: 0) {
                if bak || nieuw {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        let op = m.lijst.filter { !$0.aandacht.isEmpty }.count
                        Text(bak ? (m.importeur.verbonden.isEmpty ? "Hier staat wat je verwijderde." : "Alleen hier verwijderd, niet bij de bron.") : op == 0 ? "Alles is compleet binnengekomen." : "\(m.lijst.count - op) van \(m.lijst.count) compleet. Kijk \(op == 1 ? "die met een melding" : "de \(op) met een melding") even na.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if bak { Button("Leeg…") { wis = m.lijst.map(\.id) } } else { Button("Alles gezien") { m.nagekeken(m.lijst.map(\.id)) } }
                    }.font(.callout).padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if m.kiest || m.selectie.count > 1 { Kiesbalk(bak: bak) { wis = $0 }.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .animation(Veer.rustig, value: m.kiest || m.selectie.count > 1)
            .confirmationDialog(wis.count == 1 ? "Dit gesprek definitief verwijderen?" : "\(wis.count) gesprekken definitief verwijderen?", isPresented: .init(get: { !wis.isEmpty }, set: { if !$0 { wis = [] } })) {
                Button("Verwijder definitief", role: .destructive) { m.wisDefinitief(wis); wis = [] }
            } message: { Text("Tekst en audio worden van deze Mac gewist. Dit kan niet ongedaan worden gemaakt." + (m.importeur.verbonden.isEmpty ? "" : " Bij de bron verandert niets.")) }
        }
    }
    /// Zolang je met de rondjes kiest, vinkt een gewone klik op een regel die aan of uit. Met command, shift of de pijltjes kiest de lijst zelf.
    private var keus: Binding<Set<String>> {
        .init(get: { m.selectie }, set: { nu in
            let e = NSApp.currentEvent, klik = e.map { [.leftMouseDown, .leftMouseUp].contains($0.type) && $0.modifierFlags.isDisjoint(with: [.command, .shift]) } ?? false
            guard m.kiest, klik else { m.selectie = nu; return }
            if nu.count == 1, let id = nu.first { m.vinkAan(id) }
        })
    }
    private func rij(_ x: Gesprek, _ uitleg: Bool, _ vak: [Gesprek]) -> some View {
        Rij(g: x, uitleg: uitleg, boven: naast(x, -1, vak), onder: naast(x, 1, vak)).listRowSeparator(.hidden).listRowInsets(.init(top: 0, leading: 6, bottom: 0, trailing: 6)).listRowBackground(Color.clear).tag(x.id).draggable(m.selectie.contains(x.id) ? m.selectie.joined(separator: "\n") : x.id)
    }
    /// Is de regel erboven of eronder, in hetzelfde tijdvak, ook gekozen? Dan lopen de vlakken in elkaar over.
    private func naast(_ x: Gesprek, _ stap: Int, _ g: [Gesprek]) -> Bool {
        guard m.selectie.count > 1, m.selectie.contains(x.id), let i = g.firstIndex(where: { $0.id == x.id }), g.indices.contains(i + stap) else { return false }
        return m.selectie.contains(g[i + stap].id)
    }
    @State private var wis: [String] = []
    @State private var voorMap: [String] = []
    @State private var nieuweMap = false
}

private struct Tijdkop: View {
    let naam: String
    var body: some View { Text(naam).font(.system(size: 15, weight: .bold)).foregroundStyle(.primary).padding(.leading, 46).padding(.vertical, 3) }
}

private struct Rij: View {
    @Environment(Model.self) private var m
    let g: Gesprek
    /// Bij nieuwe gesprekken: wat er opviel.
    var uitleg = false
    var boven = false, onder = false
    /// Voornamen zijn genoeg om een gesprek te herkennen en passen wel op de regel.
    private var wie: String {
        if !g.heeftTranscript { return "Nog geen transcript" }
        let v = g.sprekers.map { $0.split(separator: " ").first.map(String.init) ?? $0 }, n = g.sprekers.count + g.zonderNaam
        if v.isEmpty { return n == 1 ? "1 spreker" : "\(n) sprekers" }
        return v.prefix(3).joined(separator: ", ") + (n > min(3, v.count) ? " +\(n - min(3, v.count))" : "")
    }
    @State private var erop = false
    private var gekozen: Bool { m.selectie.contains(g.id) }
    private var kiezen: Bool { m.kiest || m.selectie.count > 1 }
    private var knoppen: Bool { erop && !kiezen && g.verwijderd == nil }
    private var wanneer: String {
        let c = Calendar.current; if c.isDateInToday(g.start) || c.isDateInYesterday(g.start) { return kloktijd(g.start) }
        return g.start.formatted(Date.FormatStyle(locale: Locale(identifier: "nl_NL")).day().month(.abbreviated)).replacingOccurrences(of: ".", with: "") + ", " + kloktijd(g.start)
    }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Een rondje om te kiezen; anders een stip bij wat je nog niet zag.
            ZStack {
                if kiezen || erop {
                    Button { m.vinkAan(g.id) } label: {
                        Image(systemName: kiezen && gekozen ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).symbolRenderingMode(.palette)
                            .foregroundStyle(kiezen && gekozen ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary), Huis.accent).frame(width: 28, height: 28).contentShape(.rect)
                    }.buttonStyle(.plain).help(kiezen && gekozen ? "Kies niet meer" : "Kies").accessibilityLabel(kiezen && gekozen ? "Kies \(g.titel) niet meer" : "Kies \(g.titel)")
                } else if g.nieuw { Circle().fill(Huis.accent).frame(width: 8, height: 8).accessibilityLabel("Nieuw") }
            }.frame(width: 20, height: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(g.titel).font(.system(size: 14, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(wanneer).foregroundStyle(.primary.opacity(0.85)).monospacedDigit().fixedSize()
                    Text(wie).lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        if !g.heeftAudio { Image(systemName: "speaker.slash").font(.system(size: 11)).help("Zonder geluid").accessibilityLabel("Zonder geluid") }
                        Text(kortDuur).monospacedDigit().fixedSize()
                    }.opacity(knoppen ? 0 : 1)
                }.font(.system(size: 12.5)).foregroundStyle(.secondary)
                if uitleg { ForEach(g.aandacht, id: \.self) { Text($0).font(.callout).foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) } }
            }
        }
        .padding(.vertical, 11).padding(.horizontal, 10)
        .overlay(alignment: .bottomTrailing) {
            if knoppen {
                HStack(spacing: 0) {
                    VerplaatsMenu(ids: [g.id]).menuStyle(.button).buttonStyle(Tik(maat: 28)).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
                    Button { m.verwijder([g.id]) } label: { Image(systemName: "trash") }.buttonStyle(Tik(maat: 28)).help("Verwijder").accessibilityLabel("Verwijder \(g.titel)")
                }.padding(.trailing, 4).padding(.bottom, 5)
            }
        }
        .background {
            if gekozen || erop {
                let r: CGFloat = 10
                UnevenRoundedRectangle(topLeadingRadius: boven ? 0 : r, bottomLeadingRadius: onder ? 0 : r, bottomTrailingRadius: onder ? 0 : r, topTrailingRadius: boven ? 0 : r, style: .continuous)
                    .fill(.primary.opacity(gekozen ? 0.09 : 0.045))
            }
        }
        .overlay(alignment: .bottom) { if !gekozen || onder { Rectangle().fill(.primary.opacity(0.09)).frame(height: 1).padding(.leading, 40).padding(.trailing, 10) } }
        .contentShape(.rect).onHover { erop = $0 }
        // De lijst meldt niets als je op de enige gekozen regel klikt; die gaat hier uit.
        .simultaneousGesture(TapGesture().onEnded { m.klaarMetKiezen() }, isEnabled: m.kiest && m.selectie == [g.id])
        #if DEBUG
        .task { if Proef.argument("-erop") != nil, m.lijst.dropFirst(2).first?.id == g.id { try? await Task.sleep(for: .seconds(2)); erop = true } }
        #endif
    }
    private var kortDuur: String { let m = Int((g.duur / 60).rounded()); return g.duur < 60 ? "\(Int(g.duur)) s" : m < 60 ? "\(m) min" : String(format: "%d:%02d u", m / 60, m % 60) }
}

private struct Zoeklijst: View {
    @Environment(Model.self) private var m
    private var groepen: [(Gesprek, [Treffer])] {
        var volg: [String] = [], d: [String: [Treffer]] = [:]
        for t in m.treffers { if d[t.gesprek] == nil { volg.append(t.gesprek) }; d[t.gesprek, default: []].append(t) }
        return volg.compactMap { i in m.alle[i].map { ($0, d[i]!) } }
    }
    var body: some View {
        if m.treffers.isEmpty { ContentUnavailableView.search(text: m.zoektekst) }
        else {
            List {
                ForEach(groepen, id: \.0.id) { g, t in
                    Section {
                        ForEach(t.prefix(6)) { x in
                            Button { m.open(x) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: ["titel": "textformat", "notitie": "note.text", "transcript": "text.quote", "actie": "checklist"][x.soort.rawValue]!).foregroundStyle(.secondary).frame(width: 16)
                                    Text(gemerkt(x.fragment)).lineLimit(3).multilineTextAlignment(.leading)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.plain).padding(.vertical, 2)
                        }
                        if t.count > 6 { Text("En nog \(t.count - 6) in dit gesprek").font(.callout).foregroundStyle(.secondary) }
                    } header: { Text("\(g.titel), \(g.start.formatted(Date.FormatStyle(locale: Locale(identifier: "nl_NL")).day().month().year()))") }
                }
            }
        }
    }
    /// Haalt koppen, streepjes en sterretjes uit een fragment van de notities.
    private func schoon(_ s: String) -> String {
        s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
            .joined(separator: " ").replacingOccurrences(of: "**", with: "")
    }
    private func gemerkt(_ s: String) -> AttributedString {
        var uit = AttributedString()
        for (i, d) in schoon(s).components(separatedBy: "\u{2}").enumerated() {
            let p = d.components(separatedBy: "\u{3}")
            if i == 0 { uit += AttributedString(d); continue }
            var a = AttributedString(p[0]); a.font = .body.bold(); a.foregroundColor = Huis.accent
            uit += a + AttributedString(p.dropFirst().joined())
        }
        return uit
    }
}

private struct Actielijst: View {
    @Environment(Model.self) private var m
    @State private var ookKlaar = false
    private var groepen: [(String, [Actie])] {
        var volg: [String] = [], d: [String: [Actie]] = [:]
        for a in m.acties where ookKlaar || !a.klaar { if d[a.gesprek] == nil { volg.append(a.gesprek) }; d[a.gesprek, default: []].append(a) }
        return volg.map { ($0, d[$0]!) }
    }
    var body: some View {
        List {
            Toggle("Toon ook wat klaar is", isOn: $ookKlaar).toggleStyle(.switch).controlSize(.small)
            ForEach(groepen, id: \.0) { id, a in
                Section { ForEach(a) { ActieRij(a: $0) } } header: {
                    Button { m.gekozen = id; m.tab = .acties } label: { Text(a[0].gesprekTitel) }.buttonStyle(.plain).help("Open dit gesprek")
                }
            }
        }
        .overlay { if groepen.isEmpty { ContentUnavailableView("Geen open acties", systemImage: "checkmark.circle") } }
    }
}

struct ActieRij: View {
    @Environment(Model.self) private var m
    let a: Actie
    /// "Femke om een zaal te regelen", met de naam vet in de kleur van de spreker.
    private var regel: AttributedString {
        guard let r = a.rest, let e = a.eigenaar else { return AttributedString(a.titel) }
        var n = AttributedString(e); n.font = .body.weight(.semibold)
        return n + AttributedString(" " + r)
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { m.zetKlaar(a) } label: { Image(systemName: a.klaar ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(a.klaar ? AnyShapeStyle(Huis.accent) : AnyShapeStyle(.secondary)).contentTransition(.symbolEffect(.replace)) }
                .buttonStyle(.plain).accessibilityLabel(a.klaar ? "Zet terug op open" : "Markeer als klaar")
            VStack(alignment: .leading, spacing: 2) {
                Text(regel).strikethrough(a.klaar).foregroundStyle(a.klaar ? .secondary : .primary).lineSpacing(3).textSelection(.enabled)
                let onder = [a.rest == nil ? a.eigenaar : nil, a.vanClaude ? "toegevoegd door Claude" : nil].compactMap { $0 }.joined(separator: ", ")
                if !onder.isEmpty { Text(onder.prefix(1).uppercased() + onder.dropFirst()).font(.callout).foregroundStyle(.secondary) }
            }
        }.padding(.vertical, 3)
    }
}

