import SwiftUI
import GesprekkenKit

/// Zet onderdelen naast elkaar en gaat verder op de volgende regel als het niet past.
struct Stroom: Layout {
    var ruimte: CGFloat = 8
    private func plaats(_ b: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
        var p: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, breed: CGFloat = 0
        for v in s {
            let m = v.sizeThatFits(.init(width: b, height: nil))
            if x > 0, x + m.width > b { x = 0; y += h + ruimte; h = 0 }
            p.append(.init(x: x, y: y)); x += m.width + ruimte; h = max(h, m.height); breed = max(breed, x - ruimte)
        }
        return (p, .init(width: breed, height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // macOS vraagt ook hoe hoog dit is zonder breedte. Alles onder elkaar zou dan het venster uit duwen.
        plaats(max(proposal.width ?? .infinity, 300), subviews).1
    }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = plaats(r.width, subviews).0
        for (v, q) in zip(subviews, p) { v.place(at: .init(x: r.minX + q.x, y: r.minY + q.y), proposal: .init(width: r.width, height: nil)) }
    }
}

/// Wie er meededen, in één regel. Klik voor de hele lijst.
struct Deelnemers: View {
    @Environment(Model.self) private var m
    let i: Inhoud
    @State private var open = false
    private var tekst: String {
        let p = i.personen.sorted { $0.tijd > $1.tijd }, b = p.filter(\.bekend).map(\.naam), n = p.count - b.count
        if b.isEmpty { return n == 1 ? "1 spreker zonder naam" : "\(n) sprekers zonder naam" }
        if p.count > 4 { return "\(b.prefix(3).joined(separator: ", ")) en \(p.count - min(3, b.count)) anderen" }
        return b.formatted(.list(type: .and).locale(Locale(identifier: "nl_NL"))) + (n == 0 ? "" : ", \(n) zonder naam")
    }
    var body: some View {
        if !i.personen.isEmpty {
            let h = m.herkend
            Stroom(ruimte: 10) {
                Button { open = true } label: {
                    HStack(spacing: 9) {
                        HStack(spacing: -5) { ForEach(i.personen.sorted { $0.tijd > $1.tijd }.prefix(5)) { p in Hoofdje(p: p, maat: 26).overlay { Circle().strokeBorder(Huis.papier, lineWidth: 1.5).padding(-1.5) } } }
                        Text(tekst).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.padding(.horizontal, 6).frame(height: 32)
                }
                .buttonStyle(Tik()).padding(.leading, -6).help("Sprekers en namen").popover(isPresented: $open, arrowEdge: .bottom) { Sprekersblad(i: i) }
                #if DEBUG
                .task { if Proef.argument("-blad") != nil { try? await Task.sleep(for: .seconds(2)); open = true; try? await Task.sleep(for: .seconds(1)); for v in NSApp.windows where v.isVisible && v.className.contains("Popover") { print("popover:", v.windowNumber) } } }
                #endif
                if !h.isEmpty {
                    Button { m.neemOver() } label: { Label("\(Set(h.map(\.1.naam)).sorted().formatted(.list(type: .and).locale(Locale(identifier: "nl_NL")))) herkend, neem over", systemImage: "person.wave.2").lineLimit(1) }
                        .buttonStyle(Zweef()).help("Herkend aan de stem")
                }
            }
        }
    }
}

/// Alle sprekers met hun aandeel. Kies er een om te luisteren en een naam te geven.
struct Sprekersblad: View {
    @Environment(Model.self) private var m
    let i: Inhoud
    @State private var kies: Int?
    var body: some View {
        let p = i.personen.sorted { $0.tijd > $1.tijd }, som = max(1, p.map(\.tijd).reduce(0, +))
        ZStack(alignment: .topLeading) {
            if let k = p.first(where: { $0.id == kies }) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { withAnimation(Veer.rustig) { kies = nil } } label: { Label("Sprekers", systemImage: "chevron.left").padding(.horizontal, 8) }.buttonStyle(Tik(maat: 28)).padding([.top, .leading], 10)
                    Naamblad(p: k, i: i) { withAnimation(Veer.rustig) { kies = nil } }.padding(.top, -6)
                }.transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(p) { q in SprekersRegel(p: q, deel: q.tijd / som) { withAnimation(Veer.rustig) { kies = q.id } } }
                    }.padding(8)
                }.scrollIndicators(.never).frame(maxHeight: 420).fixedSize(horizontal: false, vertical: p.count < 9).transition(.move(edge: .leading).combined(with: .opacity))
            }
        }.frame(width: 360).clipped()
    }
}
private struct SprekersRegel: View {
    @Environment(Model.self) private var m
    let p: Persoon, deel: Double, doe: () -> Void
    @State private var erop = false
    var body: some View {
        Button(action: doe) {
            HStack(spacing: 10) {
                Hoofdje(p: p, maat: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.naam).lineLimit(1)
                    if !p.bekend { Text(m.voorstel(p).map { "Misschien \($0.naam)" } ?? "Nog geen naam").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                Text(deel.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "nl_NL")))).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 10).padding(.vertical, 6).background(.primary.opacity(erop ? 0.07 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { erop = $0 }
    }
}

/// Alles waarop je klikt om een spreker een naam te geven.
struct SprekerKnop<L: View>: View {
    @Environment(Model.self) private var m
    let p: Persoon, i: Inhoud
    var proef = false
    @ViewBuilder let label: L
    @State private var open = false
    var body: some View {
        Button { open = true } label: { label }.buttonStyle(.plain)
            .help(p.bekend ? "Naam wijzigen" : "\(p.naam): zeg wie dit is").accessibilityLabel("\(p.naam), \(p.bekend ? "naam wijzigen" : m.voorstel(p).map { "misschien \($0.naam)" } ?? "nog geen naam")")
            #if DEBUG
            .task { if Proef.argument("-naamblad") == p.naam, proef { try? await Task.sleep(for: .seconds(2)); open = true; try? await Task.sleep(for: .seconds(1)); for v in NSApp.windows where v.isVisible && v.className.contains("Popover") { print("popover:", v.windowNumber) } } }
            #endif
            .popover(isPresented: $open, arrowEdge: .bottom) { Naamblad(p: p, i: i) { open = false } }
    }
}

struct Naamblad: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var speler
    let p: Persoon, i: Inhoud, dicht: () -> Void
    @State private var naam = ""
    @State private var bekenden: [String] = []
    @FocusState private var typt: Bool

    private var schoon: String { naam.trimmingCharacters(in: .whitespaces) }
    /// Eerst wie er uitgenodigd waren, dan namen die je eerder gebruikte.
    private var suggesties: [String] {
        let al = Set(i.personen.map { $0.naam.lowercased() })
        var gezien = Set<String>()
        let alles = (i.aanwezigen.map(Namen.uitAdres) + bekenden).filter { !$0.isEmpty && gezien.insert($0.lowercased()).inserted && !al.contains($0.lowercased()) }
        let z = schoon == p.naam ? "" : schoon
        return Array((z.isEmpty ? alles : alles.filter { $0.localizedStandardContains(z) && $0 != z }).prefix(8))
    }
    private var dubbel: Persoon? { i.personen.first { $0.id != p.id && $0.naam.lowercased() == schoon.lowercased() } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let v = m.voorstel(p)
            VStack(alignment: .leading, spacing: 4) {
                Text(p.bekend ? p.naam : v.map { "Is dit \($0.naam)?" } ?? "Wie is \(p.naam)?").font(.title3.weight(.semibold))
                if let v {
                    Text(i.personen.contains { $0.naam.lowercased() == v.naam.lowercased() } ? "De stem lijkt op die van \(v.naam), die al meedoet in dit gesprek. Misschien is die in tweeën geknipt." : v.zeker ? "De stem lijkt sterk op die van \(v.naam) in \(v.gesprekken == 1 ? "een ander gesprek" : "\(v.gesprekken) gesprekken")." : "De stem lijkt erop, maar zeker is het niet. Luister even mee.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if speler.klaar || !p.fragmenten.isEmpty {
                VStack(alignment: .leading, spacing: 2) { ForEach(p.fragmenten, id: \.start) { Fragmentrij(f: $0, kleur: Huis.stem(p.volgorde)) } }.padding(.horizontal, -8)
            }
            if let v {
                HStack(spacing: 8) {
                    Button("Ja, dit is \(v.naam)") { bewaar(v.naam) }.buttonStyle(.borderedProminent)
                    Button("Nee") { m.nietDeStem(p, v) }.help("Stel deze naam hier niet meer voor")
                }.lineLimit(1)
            }
            TextField(v == nil ? "Naam" : "Of iemand anders", text: $naam).textFieldStyle(.roundedBorder).controlSize(.large).focused($typt).onSubmit { bewaar(schoon) }
            if let d = dubbel { Text("\(d.naam) doet al mee in dit gesprek. De twee worden samen één spreker.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !suggesties.isEmpty {
                Stroom(ruimte: 6) {
                    ForEach(suggesties, id: \.self) { s in Button(s) { bewaar(s) }.buttonStyle(.plain).font(.callout).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5).background(Huis.vlak, in: .capsule).contentShape(.capsule) }
                }
            }
            HStack {
                if p.aangepast { Button(p.sprekers.count > 1 ? "Weer splitsen" : "Naam weghalen") { m.noem(p, nil); dicht() }.help("Zet terug hoe het was") }
                Spacer()
                Button("Bewaar") { bewaar(schoon) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(schoon.isEmpty || schoon == p.naam).opacity(v != nil && schoon.isEmpty ? 0 : 1)
            }
        }
        .padding(18).frame(width: 360)
        .onAppear { naam = p.bekend ? p.naam : ""; bekenden = m.bekendeNamen(); typt = true }
        .onDisappear { speler.stopFragment() }
    }
    private func bewaar(_ n: String) { guard !n.isEmpty else { return }; if n != p.naam { m.noem(p, n) }; dicht() }
}

private struct Fragmentrij: View {
    @Environment(Speler.self) private var speler
    let f: Persoon.Fragment, kleur: Color
    @State private var erop = false
    private var eind: Double { min(f.eind, f.start + 20) }
    private var bezig: Bool { speler.speelt && speler.tot == eind && speler.tijd >= f.start - 0.5 }
    var body: some View {
        Button { if bezig { speler.stopFragment() } else { speler.speel(vanaf: f.start, tot: eind) } } label: {
            HStack(spacing: 10) {
                Image(systemName: bezig ? "stop.circle.fill" : "play.circle.fill").font(.title2).foregroundStyle(kleur)
                Text(f.tekst).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(Tijd.kort(f.start)).monospacedDigit().foregroundStyle(.secondary)
            }.font(.callout).padding(8).background(erop || bezig ? Huis.vlak : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { erop = $0 }.disabled(!speler.klaar).accessibilityLabel(bezig ? "Stop" : "Luister naar: \(f.tekst)")
    }
}
