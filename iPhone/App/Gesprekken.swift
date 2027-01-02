import SwiftUI
import Teruglezen

extension Huis {
    static let merk = kleur(0xF7DCD3, 0x55281B)
    private static let namen = [kleur(0x2F6B57, 0x7FC0A8), kleur(0x96591F, 0xDDA66F), kleur(0x3452A0, 0x98ADEB), kleur(0x7C4690, 0xCB9BDD)]
    private static let tinten = [kleur(0xA3C2B5, 0x3E6A5A), kleur(0xE0BF9C, 0x84603A), kleur(0xAEBBDF, 0x4B5E99), kleur(0xCDB2D9, 0x704F80)]
    static func naam(_ n: Int?) -> Color { n.map { namen[$0 % namen.count] } ?? stil }
    static func tint(_ n: Int?) -> Color { n.map { tinten[$0 % tinten.count] } ?? lijn }
}
extension Leesgesprek {
    func voornaam(_ n: Int?) -> String { n.flatMap { mensen.indices.contains($0) ? mensen[$0] : nil }.map { $0.bekend ? String($0.naam.split(separator: " ").first ?? "") : $0.naam } ?? "Onbekend" }
    var wie: String {
        if zinnen.isEmpty { return "Nog geen tekst" }
        let b = mensen.indices.filter { mensen[$0].bekend }.map { voornaam($0) }, n = mensen.count
        if b.isEmpty { return n <= 1 ? "1 spreker" : "\(n) sprekers" }
        if b.count <= 3, n == b.count { return b.formatted(.list(type: .and).locale(Locale(identifier: "nl_NL"))) }
        return b.prefix(2).joined(separator: ", ") + " en \(n - min(2, b.count)) anderen".replacingOccurrences(of: " 1 anderen", with: " nog iemand")
    }
}
func klok(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Locale(identifier: "nl_NL"))) }
func dag(_ d: Date, los: Bool = true) -> String {
    let k = Calendar.current; if k.isDateInToday(d) { return los ? "Vandaag" : "vandaag" }; if k.isDateInYesterday(d) { return los ? "Gisteren" : "gisteren" }
    var f = Date.FormatStyle(locale: Locale(identifier: "nl_NL")).weekday(.wide).day().month(.wide); if d < Date(timeIntervalSinceNow: -300 * 86400) { f = f.year() }
    let t = d.formatted(f); return los ? t.prefix(1).uppercased() + t.dropFirst() : t
}

/// Wie wanneer aan het woord is.
struct Spreekbalk: View {
    let stukjes: [Leesgesprek.Stukje], hoog: CGFloat
    var body: some View {
        Canvas { c, m in
            let som = max(1, stukjes.reduce(0) { $0 + $1.breed }); var x = 0.0
            for s in stukjes { let b = m.width * Double(s.breed) / Double(som); c.fill(Path(CGRect(x: x, y: 0, width: b + 0.5, height: m.height)), with: .color(Huis.tint(s.wie))); x += b }
        }.frame(height: hoog).clipShape(.rect(cornerRadius: hoog / 3)).accessibilityHidden(true)
    }
}

// MARK: Lijst

struct Gesprekken<Boven: View>: View {
    @Environment(Lezen.self) private var l
    @Environment(Voorraad.self) private var v
    @Binding var zoekt: Bool
    let instellingen: () -> Void
    @ViewBuilder let boven: Boven
    @State private var map: String?
    @State private var tekst = ""
    @State private var uit: (woorden: [String], uit: [Lezen.Treffer])?
    @FocusState private var typt: Bool
    private var vraagt: Bool { tekst.trimmingCharacters(in: .whitespaces).count > 1 }
    private var getoond: [Lezen.Gesprek] { map == nil ? l.gesprekken : l.gesprekken.filter { $0.g.map.map(Lezen.groep) == map } }
    private var dagen: [(dag: Date, gesprekken: [Lezen.Gesprek])] {
        var d: [(Date, [Lezen.Gesprek])] = []; for g in getoond { let x = Calendar.current.startOfDay(for: g.g.start); if d.last?.0 == x { d[d.count - 1].1.append(g) } else { d.append((x, [g])) } }; return d.map { (dag: $0.0, gesprekken: $0.1) }
    }
    /// Aangekomen op de Mac, maar de tekst is er nog niet.
    private var lopend: [Stuk] { let er = Set(l.gesprekken.filter { !$0.g.zinnen.isEmpty }.compactMap(\.g.opname)); return v.opMac.filter { !er.contains($0.id) && $0.opMac! > Date(timeIntervalSinceNow: -86400) } }
    var body: some View {
        List {
            HStack {
                Text("Gesprekken").font(.title.bold()).accessibilityAddTraits(.isHeader); Spacer()
                Button(action: instellingen) { Image(systemName: "slider.horizontal.3").font(.body).foregroundStyle(Huis.stil).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Instellingen").padding(.trailing, -11)
            }.regel()
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Huis.stil)
                // Zonder aanvullen: zo leert het toetsenbord geen woorden uit je gesprekken.
                TextField("Zoek in al je gesprekken", text: $tekst).focused($typt).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                if !tekst.isEmpty { Button { tekst = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Huis.stil).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Wis zoektekst").padding(.trailing, -12) }
            }.padding(.horizontal, 12).frame(minHeight: 44).background(Huis.vlak, in: .rect(cornerRadius: 12)).padding(.top, 8).regel()
            if vraagt { resultaat } else { gewoon }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1).contentMargins(.top, 8, for: .scrollContent).background(Huis.papier).scrollDismissesKeyboard(.immediately)
        .onChange(of: typt) { zoekt = typt }.onDisappear { zoekt = false }
        .task(id: vraagt ? tekst : "") {
            guard vraagt else { uit = nil; return }
            try? await Task.sleep(for: .milliseconds(120)); guard !Task.isCancelled else { return }
            let (t, g) = (tekst, l.gesprekken), w = Task.detached(priority: .userInitiated) { Lezen.zoek(t, in: g) }
            let r = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }; if !Task.isCancelled { uit = r }
        }
    }
    @ViewBuilder private var gewoon: some View {
        if l.mappen.count > 1 {
            ScrollView(.horizontal) {
                HStack(spacing: 20) { ForEach([nil] + l.mappen.map(Optional.some), id: \.self) { m in
                    Button { map = m } label: { Text(m ?? "Alles").font(.subheadline.weight(map == m ? .semibold : .regular)).foregroundStyle(map == m ? Huis.inkt : Huis.stil).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityAddTraits(map == m ? .isSelected : [])
                } }.padding(.horizontal, 24)
            }.scrollIndicators(.hidden).padding(.horizontal, -24).padding(.top, 4).regel()
        }
        boven
        if map == nil {
            ForEach(lopend) { s in
                VStack(alignment: .leading, spacing: 2) { Text(s.titel.isEmpty ? "Gesprek aan tafel" : s.titel).font(.headline).lineLimit(1); Text("Wordt uitgeschreven op je Mac").font(.subheadline).foregroundStyle(Huis.stil) }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Huis.vlak, in: .rect(cornerRadius: 14)).padding(.top, 10).regel().accessibilityElement(children: .combine)
            }
        }
        if l.gesprekken.isEmpty { Text(l.bijgewerkt == nil ? "Je gesprekken komen van je Mac zodra die in de buurt is en Manollo open staat." : "Er staan nog geen gesprekken op je Mac.").foregroundStyle(Huis.stil).padding(.top, 20).regel() }
        ForEach(dagen, id: \.dag) { d in
            Text(dag(d.dag)).font(.footnote).foregroundStyle(Huis.stil).accessibilityAddTraits(.isHeader).padding(.top, 22).padding(.bottom, 2).regel()
            ForEach(d.gesprekken) { g in Button { l.pad.append(.init(id: g.id)) } label: { Gespreksrij(g: g) }.buttonStyle(Tikrij()).regel() }
        }
    }
    @ViewBuilder private var resultaat: some View {
        if let uit {
            Text(uit.uit.isEmpty ? "Niets gevonden" : uit.uit.count == 1 ? "Gevonden in 1 gesprek" : "Gevonden in \(uit.uit.count) gesprekken").font(.footnote).foregroundStyle(Huis.stil).padding(.top, 18).regel()
            ForEach(uit.uit) { t in
                Button { l.pad.append(.init(id: t.id)) } label: {
                    HStack(alignment: .firstTextBaseline) { Text(Self.licht(t.g.g.titel, uit.woorden)).font(.headline).lineLimit(1); Spacer(); Text(Self.kort(t.g.g.start)).font(.subheadline).foregroundStyle(Huis.stil) }.padding(.top, 14).padding(.bottom, 4)
                }.buttonStyle(Tikrij()).regel()
                ForEach(t.zinnen, id: \.self) { n in
                    let z = t.g.g.zinnen[n]
                    Button { l.pad.append(.init(id: t.id, zin: n, woorden: uit.woorden)) } label: {
                        (Text(t.g.g.voornaam(z.wie) + "  ").fontWeight(.semibold).foregroundStyle(Huis.naam(z.wie)) + Text(Self.licht(Self.rond(z.tekst, uit.woorden), uit.woorden))).font(.subheadline).lineSpacing(2).lineLimit(3).multilineTextAlignment(.leading).padding(.vertical, 5)
                    }.buttonStyle(Tikrij()).regel()
                }
            }
        }
    }
    private static func kort(_ d: Date) -> String {
        let k = Calendar.current; if k.isDateInToday(d) || k.isDateInYesterday(d) { return dag(d) }
        return d.formatted(d > Date(timeIntervalSinceNow: -300 * 86400) ? Date.FormatStyle(locale: Locale(identifier: "nl_NL")).day().month(.abbreviated) : Date.FormatStyle(locale: Locale(identifier: "nl_NL")).day().month(.abbreviated).year())
    }
    static func licht(_ t: String, _ w: [String]) -> AttributedString {
        var a = AttributedString(t)
        for x in w { var van = t.startIndex; while let r = t.range(of: x, options: [.caseInsensitive, .diacriticInsensitive], range: van..<t.endIndex) { if let q = Range(r, in: a) { a[q].backgroundColor = Huis.merk }; van = r.upperBound } }
        return a
    }
    /// Een lange alinea begint vlak voor het gevonden woord.
    private static func rond(_ t: String, _ w: [String]) -> String {
        guard let r = w.compactMap({ t.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }).min(by: { $0.lowerBound < $1.lowerBound }), t.distance(from: t.startIndex, to: r.lowerBound) > 70 else { return t }
        let v = t.index(r.lowerBound, offsetBy: -40), s = t[v..<r.lowerBound].firstIndex(of: " ").map { t.index(after: $0) } ?? v; return "… " + t[s...]
    }
}
struct Tikrij: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).opacity(c.isPressed ? 0.5 : 1) } }
private struct Gespreksrij: View {
    let g: Lezen.Gesprek
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { Text(g.g.titel).font(.headline).lineLimit(2).multilineTextAlignment(.leading); Spacer(minLength: 0); Text(klok(g.g.start)).font(.subheadline).foregroundStyle(Huis.stil).monospacedDigit() }
            if !g.g.kort.isEmpty { Text(g.g.kort).font(.subheadline).foregroundStyle(Huis.stil).lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading).padding(.top, 3) }
            // Een kort gesprek heeft een korte balk; anderhalf uur vult de breedte.
            if !g.balk.isEmpty { Spreekbalk(stukjes: g.balk, hoog: 6).containerRelativeFrame(.horizontal, alignment: .leading) { b, _ in (b - 48) * max(0.26, min(1, g.g.duur / 5400)) }.padding(.top, 10) }
            Text("\(g.g.wie), \(Tijd.lang(g.g.duur))").font(.footnote).foregroundStyle(Huis.stil).padding(.top, 7)
        }.padding(.vertical, 12).accessibilityElement(children: .combine)
    }
}

// MARK: Eén gesprek

struct Gesprekscherm: View {
    @Environment(Lezen.self) private var l
    let plek: Lezen.Plek
    @State private var transcript = false
    @State private var klaar = false
    private struct Blok: Identifiable { let id: Int, wie: Int?, start: Double; var tekst: String; var tot: Int }
    private static func blokken(_ g: Leesgesprek) -> [Blok] {
        var b: [Blok] = []; for (n, z) in g.zinnen.enumerated() { if let k = b.last, k.wie == z.wie, k.tekst.count + z.tekst.count < 700 { b[b.count - 1].tekst += " " + z.tekst; b[b.count - 1].tot = n } else { b.append(.init(id: n, wie: z.wie, start: z.start, tekst: z.tekst, tot: n)) } }; return b
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if !l.pad.isEmpty { l.pad.removeLast() } } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").fontWeight(.medium); Text("Gesprekken") }.foregroundStyle(Huis.stil).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).padding(.horizontal, 20)
            if let g = l.gesprekken.first(where: { $0.id == plek.id }) { inhoud(g) } else { Text("Dit gesprek staat niet meer op je iPhone.").foregroundStyle(Huis.stil).padding(24); Spacer() }
        }.frame(maxWidth: .infinity, alignment: .leading).background(Huis.papier).toolbar(.hidden, for: .navigationBar)
            .onAppear { if !klaar { klaar = true; transcript = plek.zin != nil } }
    }
    private func inhoud(_ x: Lezen.Gesprek) -> some View {
        let g = x.g, b = Self.blokken(g)
        return ScrollViewReader { r in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(g.titel).font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text(["\(dag(g.start)), \(klok(g.start))", Tijd.lang(g.duur), g.map].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(Huis.stil).padding(.top, 5)
                        if !x.balk.isEmpty { Spreekbalk(stukjes: x.balk, hoog: 18).padding(.top, 18); Aandeel(g: g).padding(.top, 10) }
                        HStack(spacing: 24) { tab("Kort", false); tab("Transcript", true) }.padding(.top, 14)
                    }.padding(.bottom, 18)
                    if transcript {
                        if b.isEmpty { Text("De tekst komt zodra je Mac het gesprek heeft uitgeschreven.").foregroundStyle(Huis.stil) }
                        ForEach(b) { k in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) { Text(g.voornaam(k.wie)).fontWeight(.semibold).foregroundStyle(Huis.naam(k.wie)); Spacer(); Text(Tijd.kort(k.start)).foregroundStyle(Huis.stil).monospacedDigit() }.font(.subheadline)
                                Text(Gesprekken<EmptyView>.licht(k.tekst, plek.woorden)).lineSpacing(4)
                            }.padding(.bottom, 20).id(k.id).accessibilityElement(children: .combine)
                        }
                    } else { kort(g) }
                }.padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 40)
            }
            .task(id: transcript) {
                guard transcript, let z = plek.zin, let k = b.first(where: { $0.id <= z && z <= $0.tot }) else { return }
                // De hoogtes zijn pas bekend als de tekst er staat, daarom nog een keer.
                for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(60)); r.scrollTo(k.id, anchor: .init(x: 0, y: 0.3)) }
            }
        }
    }
    private func tab(_ t: String, _ w: Bool) -> some View {
        Button { transcript = w } label: { Text(t).fontWeight(transcript == w ? .semibold : .regular).foregroundStyle(transcript == w ? Huis.inkt : Huis.stil).frame(minHeight: 44).overlay(alignment: .bottom) { if transcript == w { Huis.inkt.frame(height: 2).offset(y: -5) } }.contentShape(.rect) }.buttonStyle(.plain).accessibilityAddTraits(transcript == w ? .isSelected : [])
    }
    @ViewBuilder private func kort(_ g: Leesgesprek) -> some View {
        if g.kort.isEmpty, g.notities.isEmpty, g.taken.isEmpty { Text(g.zinnen.isEmpty ? "De samenvatting komt zodra je Mac het gesprek heeft uitgeschreven." : "Bij dit gesprek is geen samenvatting.").foregroundStyle(Huis.stil) }
        if !g.kort.isEmpty { Text(g.kort).font(.system(.body)).lineSpacing(6) }
        if !g.taken.isEmpty {
            Text("Te doen").font(.headline).padding(.top, g.kort.isEmpty ? 0 : 26).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(Array(g.taken.enumerated()), id: \.offset) { _, t in
                let n = t.wie.flatMap { w in g.mensen.firstIndex { $0.naam == w } }
                VStack(alignment: .leading, spacing: 2) {
                    if let w = t.wie { Text(w + (t.klaar ? ", gedaan" : "")).font(.subheadline.weight(.semibold)).foregroundStyle(Huis.naam(n)) }
                    Text(t.tekst).strikethrough(t.klaar, color: Huis.stil).foregroundStyle(t.klaar ? Huis.stil : Huis.inkt).lineSpacing(3)
                }.padding(.vertical, 8).accessibilityElement(children: .combine)
            }
        }
        if !g.notities.isEmpty { Opmaak(tekst: g.notities).padding(.top, g.kort.isEmpty && g.taken.isEmpty ? 0 : 26) }
    }
}
/// Wie hoeveel sprak.
private struct Aandeel: View {
    let g: Leesgesprek
    var body: some View {
        let som = max(1, g.mensen.reduce(0) { $0 + $1.tijd }), l = g.mensen.indices.sorted { g.mensen[$0].tijd > g.mensen[$1].tijd }.prefix(6)
        Omloop(tussen: 16) { ForEach(Array(l), id: \.self) { n in
            HStack(spacing: 6) { Circle().fill(Huis.tint(n)).frame(width: 8, height: 8); Text(g.voornaam(n)); Text("\(Int((g.mensen[n].tijd / som * 100).rounded()))%").foregroundStyle(Huis.stil).monospacedDigit() }.font(.subheadline).accessibilityElement(children: .combine)
        } }
    }
}
private struct Omloop: Layout {
    let tussen: CGFloat
    private func leg(_ b: CGFloat, _ s: Subviews) -> ([CGPoint], CGFloat) {
        var p: [CGPoint] = [], x = 0.0, y = 0.0, h = 0.0
        for v in s { let m = v.sizeThatFits(.unspecified); if x > 0, x + m.width > b { x = 0; y += h + 6; h = 0 }; p.append(.init(x: x, y: y)); x += m.width + tussen; h = max(h, m.height) }
        return (p, y + h)
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { let b = p.width ?? 300; return .init(width: b, height: leg(b, s).1) }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) { for (v, p) in zip(s, leg(r.width, s).0) { v.place(at: .init(x: r.minX + p.x, y: r.minY + p.y), proposal: .unspecified) } }
}

/// Notities met koppen, punten en vet.
private struct Opmaak: View {
    private enum Blok { case kop(String), punt(String, Int), vak(String, Bool), tekst(String) }
    private let blokken: [Blok]
    init(tekst: String) {
        var b: [Blok] = []
        for r in tekst.components(separatedBy: .newlines) {
            let s = r.trimmingCharacters(in: .whitespaces), diep = r.prefix { $0 == " " || $0 == "\t" }.count / 2
            if s.isEmpty { continue }
            if s.hasPrefix("#") {
                let k = s.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces); if case .kop(let v) = b.last, v != "Samengevat door Claude" { b.removeLast() }
                b.append(.kop(["Key Points": "Kernpunten", "Action Items": "Acties", "Summary": "Samenvatting", "Overview": "Overzicht"][k] ?? k))
            } else if let v = ["- [ ] ", "- [x] ", "- [X] "].first(where: s.hasPrefix) { b.append(.vak(String(s.dropFirst(6)), v != "- [ ] ")) }
            else if s.hasPrefix("- ") || s.hasPrefix("* ") { b.append(.punt(String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces), diep)) }
            else { b.append(.tekst(s)) }
        }
        if case .kop = b.last { b.removeLast() }
        blokken = b
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blokken.enumerated()), id: \.offset) { n, b in
                switch b {
                case .kop(let t): Text(rijk(t)).font(.headline).padding(.top, n == 0 ? 0 : 16).accessibilityAddTraits(.isHeader)
                case .punt(let t, let d): HStack(alignment: .firstTextBaseline, spacing: 10) { Circle().fill(Huis.stil).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }; Text(rijk(t)).lineSpacing(4) }.padding(.leading, CGFloat(min(d, 3)) * 14)
                case .vak(let t, let k): HStack(alignment: .firstTextBaseline, spacing: 10) { Image(systemName: k ? "checkmark.square" : "square").foregroundStyle(Huis.stil); Text(rijk(t)).lineSpacing(4) }
                case .tekst(let t): Text(rijk(t)).lineSpacing(4)
                }
            }
        }
    }
    private func rijk(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        // Een link uit een gesprek openen we niet ongemerkt.
        for r in a.runs where r.link != nil { a[r.range].link = nil }; return a
    }
}

// MARK: Slot en toestemming

struct Slot: View {
    @Environment(Lezen.self) private var l
    @Environment(Voorraad.self) private var v
    @Environment(Verzender.self) private var z
    let instellingen: () -> Void
    private var stuk: Bool { l.melding?.contains("opnieuw op") == true }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); Button(action: instellingen) { Image(systemName: "slider.horizontal.3").foregroundStyle(Huis.stil).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Instellingen").padding(.trailing, -11) }.padding(.top, 8)
            Spacer()
            Image(systemName: "lock").font(.title2).foregroundStyle(Huis.stil).accessibilityHidden(true)
            Text("Je gesprekken zijn op slot").font(.title3.weight(.semibold)).padding(.top, 16).accessibilityAddTraits(.isHeader)
            Text(l.melding ?? "Opnemen kan altijd. Teruglezen kan alleen jij.").foregroundStyle(Huis.stil).multilineTextAlignment(.center).padding(.top, 6)
            Button(stuk ? "Haal opnieuw op" : "Open met Face ID") { Task { if stuk, let m = v.mac { l.zetUit(); await l.zetAan(m.sleutel); z.opnieuw() } else { await l.ontgrendel(); z.ga() } } }
                .buttonStyle(Donker()).padding(.top, 24).opacity(l.stand == .opent ? 0 : 1).overlay { if l.stand == .opent { ProgressView() } }
            if !v.wachtend.isEmpty { Text(v.wachtend.count == 1 ? "1 opname wacht op je Mac." : "\(v.wachtend.count) opnames wachten op je Mac.").font(.subheadline).foregroundStyle(Huis.stil).padding(.top, 22) }
            Spacer(); Spacer()
        }.padding(.horizontal, 24).frame(maxWidth: .infinity).background(Huis.papier).toolbar(.hidden, for: .navigationBar)
    }
}
struct Donker: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.font(.callout.weight(.semibold)).padding(.horizontal, 24).frame(minHeight: 50).foregroundStyle(Huis.papier).background(Huis.inkt, in: .capsule).contentShape(.capsule).opacity(c.isPressed ? 0.7 : 1) }
}

/// Op het beginscherm zolang lezen nog niet aanstaat.
struct Leesvraagkaart: View {
    @Environment(Lezen.self) private var l
    @Environment(Voorraad.self) private var v
    @Environment(Verzender.self) private var z
    @State private var druk = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch l.stand {
            case .vraagt:
                Text("Keur het goed op je Mac").font(.headline)
                Text(l.code).font(.title2.weight(.semibold)).monospacedDigit().padding(.vertical, 6).accessibilityLabel(l.code.map(String.init).joined(separator: " "))
                Text("Open Manollo op je Mac en kijk of daar dezelfde code staat.").font(.subheadline).foregroundStyle(Huis.stil)
                Button("Stop") { l.zetUit() }.buttonStyle(.plain).font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(.rect)
            case .geweigerd:
                Text("Je Mac heeft dit geweigerd").font(.headline); opnieuw("Vraag opnieuw")
            default:
                Text("Lees je gesprekken hier terug").font(.headline)
                Text(l.melding ?? "De tekst komt versleuteld op je iPhone, achter Face ID. Het geluid blijft op je Mac.").font(.subheadline).foregroundStyle(Huis.stil)
                opnieuw("Vraag je Mac")
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4).background(Huis.vlak, in: .rect(cornerRadius: 14)).padding(.top, 12)
    }
    private func opnieuw(_ t: String) -> some View {
        Button(t) { guard let m = v.mac else { return }; druk = true; Task { l.zetUit(); await l.zetAan(m.sleutel); druk = false; z.opnieuw() } }.disabled(druk).buttonStyle(.plain).font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(.rect)
    }
}
