import SwiftUI
import GesprekkenKit

struct Detail: View {
    @Environment(Model.self) private var m
    let g: Gesprek, i: Inhoud
    @State private var hoogte: CGFloat = 700
    var body: some View {
        @Bindable var m = m
        Group {
            switch m.tab {
            case .notities: Notities(i: i) { Kop(g: g, i: i) }
            case .transcript: Transcript(i: i) { Kop(g: g, i: i) }
            case .acties: Acties(i: i) { Kop(g: g, i: i) }
            }
        }
        // De speler zweeft; de tekst loopt eronderdoor.
        .safeAreaInset(edge: .bottom, spacing: 0) { if g.heeftAudio { Spelerbalk(i: i, hoogte: hoogte) } }
        // Anders telt het venster de hoogte bij de smalste breedte mee en valt de speler eraf.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hoogte = $0 }
        .background(Huis.papier)
        .toolbar {
            // Bij het gesprek, niet midden in het venster: anders hangt hij over de lijst heen.
            ToolbarItem {
                Picker("Onderdeel", selection: $m.tab.animation(Veer.vlot)) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            ToolbarSpacer(.flexible)
            // Samen in één vak, zonder pijltjes erachter.
            ToolbarItemGroup {
                if g.verwijderd == nil { VerplaatsMenu(ids: [g.id]).menuIndicator(.hidden).help("Verplaats naar een map") }
                Menu("Deel", systemImage: "square.and.arrow.up") {
                    Button("Transcript als tekst…", systemImage: "doc.text") { m.exporteerTranscript() }.disabled(!g.heeftTranscript)
                    Button("Audio…", systemImage: "waveform") { m.exporteerAudio() }.disabled(!g.heeftAudio)
                }.menuIndicator(.hidden).help("Bewaar als bestand")
                if g.verwijderd == nil { Button("Verwijder", systemImage: "trash") { m.verwijder([g.id]) }.help("Naar de prullenbak") }
            }
        }
    }
}

/// Titel, datum en deelnemers. Scrolt mee met de tekst.
private struct Kop: View {
    @Environment(Model.self) private var m
    let g: Gesprek, i: Inhoud
    @State private var titel = ""
    @State private var wijzig = false
    @FocusState private var bewerkt: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if wijzig { TextField("Titel", text: $titel).textFieldStyle(.plain).focused($bewerkt).onAppear { bewerkt = true }.onExitCommand { titel = g.titel; bewerkt = false } }
                    else { Text(g.titel).lineLimit(3).fixedSize(horizontal: false, vertical: true).contentShape(.rect).onTapGesture { wijzig = true }.help("Klik om de titel te wijzigen").accessibilityAddTraits(.isButton) }
                }.font(.title.weight(.bold))
                    .onSubmit { m.hernoem(titel); bewerkt = false }
                    .onChange(of: bewerkt) { _, nu in if !nu { if titel.trimmingCharacters(in: .whitespaces).isEmpty { titel = g.titel } else if titel != g.titel { m.hernoem(titel) }; wijzig = false } }
                Text("\(dagnaam(g.start)) om \(kloktijd(g.start)), \(Tijd.duur(g.duur))\(i.mappen.isEmpty ? "" : ", in \(i.mappen.joined(separator: " en "))")").foregroundStyle(.secondary)
            }
            if g.verwijderd == nil, g.heeftTranscript, !wijzig { if g.controle { Controlekaart(g: g, i: i) { wijzig = true }.id(g.id) } else { Titelregel(g: g) } }
            if g.verwijderd != nil {
                HStack(spacing: 10) { Label("Dit gesprek ligt in de prullenbak.", systemImage: "trash").foregroundStyle(.secondary); Button("Zet terug") { m.zetTerug([g.id]) }.controlSize(.small) }.font(.callout)
            }
            Deelnemers(i: i)
        }.padding(.bottom, 14).onAppear { titel = g.titel }.onChange(of: g.titel) { oud, t in if !wijzig || titel == oud { titel = t } }.onChange(of: g.id) { wijzig = false }
    }
}

/// Onder de titel: een voorstel op basis van wat er is gezegd.
private struct Titelregel: View {
    @Environment(Model.self) private var m
    let g: Gesprek
    var body: some View {
        HStack(spacing: 8) {
            switch m.titelstap[g.id] {
            case .bezig: ProgressView().controlSize(.small); Text("Titel bedenken").foregroundStyle(.secondary)
            case .voorstel(let t):
                Text(t).fontWeight(.medium).lineLimit(2)
                Button("Gebruik") { m.neemTitel(g.id) }.buttonStyle(Paneelknop(hoofd: true))
                Button("Andere") { m.stelTitelVoor(g.id) }.buttonStyle(Paneelknop())
                Button { m.geenTitel(g.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Houd de titel zoals hij is").accessibilityLabel("Houd de titel zoals hij is")
            case .bedacht(let oud):
                Text("Titel aangepast").foregroundStyle(.secondary)
                Button("Andere") { m.stelTitelVoor(g.id) }.buttonStyle(Paneelknop())
                Button("Zet terug") { m.zetTitelTerug(g.id) }.buttonStyle(Paneelknop()).help("Terug naar: \(oud)")
            case .mislukt(let f) where !f.isEmpty: Text(f).foregroundStyle(.secondary); Button("Probeer opnieuw") { m.stelTitelVoor(g.id) }.buttonStyle(Paneelknop())
            default: Button("Stel een titel voor") { m.stelTitelVoor(g.id) }.buttonStyle(Paneelknop())
            }
        }.font(.callout).padding(m.titelstap[g.id].map { if case .voorstel = $0 { true } else { false } } ?? false ? 8 : 0).padding(.leading, m.titelstap[g.id].map { if case .voorstel = $0 { true } else { false } } ?? false ? 6 : 0)
            .background { if case .voorstel = m.titelstap[g.id] { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Huis.vlak) } }
            .animation(Veer.vlot, value: m.titelstap[g.id])
    }
}

private struct Kortom: View {
    @Environment(Model.self) private var m
    let v: Samenvatting
    var body: some View {
        Text(v.kort).font(.title3).lineSpacing(5).padding(.bottom, 4)
        if !v.punten.isEmpty { Opmaak(tekst: v.punten.map { "- " + $0 }.joined(separator: "\n")) }
        HStack(spacing: 10) {
            Text("Gemaakt op je Mac. Kan fouten bevatten.").foregroundStyle(.secondary)
            Button("Maak opnieuw") { if let g = m.huidig { m.vatOpnieuwSamen(g.id) } }.buttonStyle(.plain).foregroundStyle(Huis.accent)
        }.font(.callout).padding(.top, 8)
    }
}

/// Wat Claude schreef. Staat apart, zodat duidelijk blijft wat van jou is.
private struct Claudenotule: View {
    @Environment(Model.self) private var m
    let id: String, tekst: String
    @State private var weg = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Notule van Claude").foregroundStyle(.secondary); Spacer()
                Button("Haal weg") { weg = true }.buttonStyle(Paneelknop())
            }
            Opmaak(tekst: tekst)
        }
        .padding(18).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Huis.vlak)).padding(.bottom, 14)
        .confirmationDialog("De notule van Claude weghalen?", isPresented: $weg) { Button("Haal weg", role: .destructive) { m.wisNotule(id) } } message: { Text("Je eigen notities en het transcript blijven staan.") }
    }
}

private struct Notities<K: View>: View {
    @Environment(Model.self) private var m
    let i: Inhoud
    @ViewBuilder let kop: K
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                kop
                if !i.notule.isEmpty, let g = m.huidig { Claudenotule(id: g.id, tekst: i.notule) }
                if let v = i.samenvatting { Kortom(v: v) }
                else if let g = m.huidig, g.heeftTranscript, i.notities.isEmpty, i.kernpunten.isEmpty {
                    if m.vatSamen == g.id { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Samenvatting maken op je Mac").foregroundStyle(.secondary) } }
                    else if let f = m.geenSamenvatting[g.id] { Text(f).foregroundStyle(.secondary) }
                    else if !Titelmaker.kan { Text(Titelmaker.waaromNiet).foregroundStyle(.secondary) }
                    else { Text("De samenvatting komt zo.").foregroundStyle(.secondary) }
                }
                if !i.notities.isEmpty { Opmaak(tekst: i.notities) }
                else if !i.kernpunten.isEmpty { Opmaak(tekst: "### Kernpunten\n" + i.kernpunten.map { "- " + $0 }.joined(separator: "\n")) }
                if !i.eigenNotities.isEmpty { Opmaak(tekst: "### Eigen notities\n" + i.eigenNotities) }
                if i.notities.isEmpty && i.kernpunten.isEmpty && i.eigenNotities.isEmpty && i.notule.isEmpty && m.huidig?.heeftTranscript != true { Text("Bij dit gesprek zijn geen notities.").foregroundStyle(.secondary) }
            }
            .textSelection(.enabled).frame(maxWidth: 720, alignment: .leading).padding(.horizontal, 36).padding(.top, 14).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Eenvoudige opmaak van de notities van Krisp: koppen, punten en vet.
struct Opmaak: View {
    private enum Blok { case kop(String), punt(String, Int), vak(String, Bool), tekst(String) }
    private let blokken: [Blok]
    init(tekst: String) {
        var b: [Blok] = []
        for r in tekst.components(separatedBy: .newlines) {
            let s = r.trimmingCharacters(in: .whitespaces), diep = r.prefix { $0 == " " || $0 == "\t" }.count / 2
            if s.isEmpty { continue }
            if s.hasPrefix("#") {
                let k = s.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if case .kop = b.last { b.removeLast() }
                b.append(.kop(["Key Points": "Kernpunten", "Action Items": "Acties", "Summary": "Samenvatting", "Overview": "Overzicht"][k] ?? k))
            } else if let v = ["- [ ] ", "- [x] ", "- [X] "].first(where: s.hasPrefix) { b.append(.vak(String(s.dropFirst(6)), v != "- [ ] ")) }
            else if s.hasPrefix("- ") || s.hasPrefix("* ") { b.append(.punt(String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces), diep)) }
            else { b.append(.tekst(s)) }
        }
        if case .kop = b.last { b.removeLast() }
        blokken = b
    }
    var body: some View {
        ForEach(Array(blokken.enumerated()), id: \.offset) { n, b in
            switch b {
            case .kop(let t): Text(rijk(t)).font(.title3.weight(.semibold)).padding(.top, n == 0 ? 0 : 14)
            case .punt(let t, let d): HStack(alignment: .firstTextBaseline, spacing: 10) { Circle().fill(.secondary).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }; Text(rijk(t)).lineSpacing(3) }.padding(.leading, CGFloat(d) * 18)
            case .vak(let t, let k): Label { Text(rijk(t)) } icon: { Image(systemName: k ? "checkmark.square" : "square") }
            case .tekst(let t): Text(rijk(t)).lineSpacing(3)
            }
        }
    }
    private func rijk(_ s: String) -> AttributedString { (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s) }
}

private struct Acties<K: View>: View {
    let i: Inhoud
    @ViewBuilder let kop: K
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                kop
                if i.acties.isEmpty { Text("Bij dit gesprek zijn geen acties.").foregroundStyle(.secondary) }
                ForEach(i.acties) { a in ActieRij(a: a) }
            }.frame(maxWidth: 720, alignment: .leading).padding(.horizontal, 36).padding(.top, 14).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Transcript<K: View>: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var speler
    let i: Inhoud
    @ViewBuilder let kop: K
    @State private var volg = true
    @State private var bewerk: Alinea?
    @State private var nu: Int?

    private func huidige(_ t: Double) -> Int? {
        var l = 0, h = i.alineas.count
        while l < h { let c = (l + h) / 2; if i.alineas[c].start <= t + 0.05 { l = c + 1 } else { h = c } }
        return l > 0 ? i.alineas[l - 1].id : nil
    }

    var body: some View {
        let wie = i.wie
        if i.alineas.isEmpty {
            ScrollView {
                VStack(alignment: .leading) { kop; if let g = m.huidig { TranscriptKomt(g: g) } }.padding(.horizontal, 36).padding(.top, 14)
            }
        }
        else {
            ScrollViewReader { lees in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        kop.padding(.leading, 12)
                        ForEach(Array(i.alineas.enumerated()), id: \.element.id) { n, a in
                            AlineaRij(a: a, i: i, persoon: a.spreker.flatMap { wie[$0] }, kop: n == 0 || i.alineas[n - 1].spreker.flatMap { wie[$0]?.id } != a.spreker.flatMap { wie[$0]?.id }, actief: a.id == nu, rust: speler.speelt && volg && nu != nil && a.id != nu, bewerk: { bewerk = a })
                                .id(a.id)
                        }
                    }.frame(maxWidth: 780, alignment: .leading).padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onScrollPhaseChange { _, f in if f == .interacting { volg = false } }
                .animation(Veer.rustig, value: volg)
                .overlay(alignment: .bottom) {
                    if !volg, speler.speelt { Button { volg = true; if let n = nu { withAnimation { lees.scrollTo(n, anchor: .center) } } } label: { Label("Volg de audio", systemImage: "arrow.down.to.line") }.buttonStyle(Zweef()).padding(14).transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .onChange(of: speler.tijd) { oud, t in
                    // Spoelen neemt de tekst altijd mee, ook als de audio stilstaat.
                    let h = t > 0 ? huidige(t) : nil, sprong = abs(t - oud) > 0.25
                    if sprong { volg = true }
                    guard h != nu else { return }
                    nu = h
                    if volg, sprong || speler.speelt, let h { withAnimation(abs(t - oud) > 60 ? nil : Veer.rustig) { lees.scrollTo(h, anchor: .center) } }
                }
                .onChange(of: m.doel, initial: true) { _, d in
                    guard let d else { return }
                    nu = d; volg = false
                    Task { try? await Task.sleep(for: .milliseconds(60)); lees.scrollTo(d, anchor: .center); m.doel = nil }
                }
            }
            .sheet(item: $bewerk) { a in AlineaBlad(a: a) }
            #if DEBUG
            .task { if Proef.argument("-alinea") != nil { try? await Task.sleep(for: .seconds(1)); bewerk = i.alineas.first } }
            #endif
        }
    }
}

private struct AlineaRij: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var speler
    let a: Alinea, i: Inhoud, persoon: Persoon?, kop: Bool, actief: Bool, rust: Bool, bewerk: () -> Void
    @State private var erop = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group { if kop, let p = persoon { SprekerKnop(p: p, i: i) { Hoofdje(p: p, maat: 28, praat: actief && speler.speelt) } } else { Color.clear.frame(height: 1) } }.frame(width: 28).padding(.top, kop ? 16 : 0)
          VStack(alignment: .leading, spacing: 1) {
            if kop {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let p = persoon {
                        SprekerKnop(p: p, i: i) { Text(p.bekend ? p.naam : m.voorstel(p).map { "\($0.naam)?" } ?? p.naam).fontWeight(.semibold).foregroundStyle(p.bekend ? .primary : .secondary).contentShape(.rect) }
                    } else { Text("Onbekende spreker").fontWeight(.semibold).foregroundStyle(.secondary) }
                    Text(Tijd.kort(a.start)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(.leading, 8).padding(.top, 18)
            }
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(a.tekst).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading).opacity(rust ? 0.45 : 1)
                if !kop { Text(Tijd.kort(a.start)).font(.callout.monospacedDigit()).foregroundStyle(.tertiary).opacity(erop ? 1 : 0) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.primary.opacity(erop ? 0.055 : actief && !speler.speelt ? 0.07 : 0), in: .rect(cornerRadius: 8))
            .animation(.easeOut(duration: 0.3), value: rust).animation(.easeOut(duration: 0.12), value: erop)
            .contentShape(.rect)
            .onTapGesture { speler.speel(vanaf: a.start) }
            .onHover { erop = $0 }
            .accessibilityAddTraits(.isButton).accessibilityHint("Speel af vanaf hier")
            .contextMenu {
                Button("Speel af vanaf hier") { speler.speel(vanaf: a.start) }
                Button("Kopieer tekst") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a.tekst, forType: .string) }
                Button("Verbeter tekst…", action: bewerk)
                Divider()
                Menu("Gezegd door") { toewijzen([a]) }
                let blok = i.blok(van: a)
                if blok.count > 1 { Menu("Hele beurt gezegd door") { toewijzen(blok) } }
            }
          }
        }
    }
    @ViewBuilder private func toewijzen(_ r: [Alinea]) -> some View {
        ForEach(i.personen.filter { $0.id != persoon?.id }) { p in Button(p.naam) { m.wijsToe(r, p) } }
        Divider()
        Button("Iemand anders") { m.wijsToe(r, nil) }
    }
}

private struct AlineaBlad: View {
    @Environment(Model.self) private var m
    @Environment(\.dismiss) private var weg
    let a: Alinea
    @State private var tekst = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tekst verbeteren").font(.title2.weight(.semibold))
            TextEditor(text: $tekst).font(.body).lineSpacing(4).frame(height: 180).padding(8).background(Huis.vlak, in: .rect(cornerRadius: 8)).scrollContentBackground(.hidden)
            HStack { Spacer(); Button("Annuleer") { weg() }.keyboardShortcut(.cancelAction); Button("Bewaar") { m.verbeter(a, tekst); weg() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 560).onAppear { tekst = a.tekst }
        #if DEBUG
        .task { if Proef.argument("-alinea") != nil { try? await Task.sleep(for: .seconds(1)); m.verbeter(a, a.tekst + " Gevelbedrijf Kwistenborg"); let b = m.inhoud?.alineas.first { $0.id == a.id }; if let b { m.verbeter(b, b.tekst.replacingOccurrences(of: "Kwistenborg", with: "Kwistenburgh")) }; weg() } }
        #endif
    }
}

extension Inhoud {
    struct Beurt { let start: Double, eind: Double, persoon: Persoon? }
    var wie: [Int: Persoon] { Dictionary(uniqueKeysWithValues: personen.flatMap { p in p.sprekers.map { ($0, p) } }) }
    /// Aaneengesloten stukken van dezelfde persoon. De laatste loopt door tot het einde.
    var beurten: [Beurt] {
        let w = wie; var uit: [(Double, Persoon?)] = []
        for a in alineas { let p = a.spreker.flatMap { w[$0] }; if uit.isEmpty || uit.last!.1?.id != p?.id { uit.append((a.start, p)) } }
        return uit.enumerated().map { n, b in Beurt(start: b.0, eind: n + 1 < uit.count ? uit[n + 1].0 : .infinity, persoon: b.1) }
    }
    func blok(van a: Alinea) -> [Alinea] {
        guard let n = alineas.firstIndex(where: { $0.id == a.id }) else { return [a] }
        let w = wie, p = { (x: Alinea) in x.spreker.flatMap { w[$0]?.id } }
        var l = n, h = n
        while l > 0, p(alineas[l - 1]) == p(a) { l -= 1 }
        while h + 1 < alineas.count, p(alineas[h + 1]) == p(a) { h += 1 }
        return Array(alineas[l...h])
    }
}
