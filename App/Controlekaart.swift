import SwiftUI
import GesprekkenKit

/// Een paar vragen na een nieuw transcript, één tegelijk: titel, map en wie er sprak.
struct Controlekaart: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var speler
    let g: Gesprek, i: Inhoud, typTitel: () -> Void
    @State private var gehad = Set<String>()
    @State private var mappen: [GesprekkenKit.Map] = []
    @State private var nieuweMap = false
    @State private var naam = ""

    private enum Vraag: Hashable { case titel, map, spreker(Int)
        var id: String { switch self { case .titel: "titel"; case .map: "map"; case .spreker(let n): "s\(n)" } } }
    /// Wie maar even iets zei, is geen vraag waard.
    private var naamlozen: [Persoon] { let som = max(1, i.personen.reduce(0) { $0 + $1.tijd }); return Array(i.personen.filter { !$0.bekend && $0.tijd / som > 0.08 }.sorted { $0.tijd > $1.tijd }.prefix(4)) }
    private var open: [Vraag] { ([.titel, .map] + naamlozen.map { .spreker($0.id) }).filter { !gehad.contains($0.id) } }
    private func klaar(_ v: Vraag) { speler.stopFragment(); withAnimation(Veer.rustig) { _ = gehad.insert(v.id) }; naam = ""; if open.isEmpty { m.nagekekenKlaar(g.id) } }

    var body: some View {
        if let v = open.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(kop(v)).font(.headline)
                    Spacer()
                    Text(open.count == 1 ? "Laatste vraag" : "Nog \(open.count) vragen").font(.callout).foregroundStyle(.secondary)
                }
                Group {
                    switch v {
                    case .titel: titel
                    case .map: map
                    case .spreker(let n): if let p = i.personen.first(where: { $0.id == n }) { spreker(p) }
                    }
                }.id(v).transition(.opacity)
            }
            .padding(16).background(Huis.accent.opacity(0.09), in: .rect(cornerRadius: 16, style: .continuous)).frame(maxWidth: 640, alignment: .leading)
            .task(id: "\(g.id) \(g.titel) \(i.samenvatting != nil)") { mappen = await m.mapvoorstellen(g.id) }
            #if DEBUG
            .task { if let n = Proef.argument("-stap").flatMap(Int.init) { gehad = Set(open.prefix(n).map(\.id)) } }
            #endif
            .modifier(MapNaam(titel: "Nieuwe map", open: $nieuweMap, begin: "") { m.nieuweMap($0, met: [g.id]); klaar(.map) })
        }
    }
    private func kop(_ v: Vraag) -> String {
        switch v {
        case .titel: "Klopt deze titel?"
        case .map: g.map == nil ? "In welke map hoort dit?" : "Staat dit in de goede map?"
        case .spreker(let n): "Wie is \(i.personen.first { $0.id == n }?.naam ?? "dit")?"
        }
    }

    @ViewBuilder private var titel: some View {
        let bezig = m.titelstap[g.id] == .bezig || (m.vatSamen == g.id && Titelhulp.algemeen(g.titel))
        Stroom {
            if bezig { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Titel bedenken").foregroundStyle(.secondary) }.frame(height: 28) }
            else {
                Button("Ja") { klaar(.titel) }.buttonStyle(Paneelknop(hoofd: true))
                if case .voorstel(let t) = m.titelstap[g.id] { Button(t) { m.neemTitel(g.id); klaar(.titel) }.buttonStyle(Paneelknop()).lineLimit(1) }
                Button("Ander voorstel") { m.stelTitelVoor(g.id) }.buttonStyle(Paneelknop())
                Button("Zelf typen") { klaar(.titel); typTitel() }.buttonStyle(Paneelknop())
            }
        }
    }

    @ViewBuilder private var map: some View {
        Stroom {
            if let n = g.map { Button { klaar(.map) } label: { kleurnaam("Ja, \(GesprekkenKit.Map.kort(n))", n, false) }.buttonStyle(Paneelknop(hoofd: true)) }
            ForEach(Array(mappen.filter { $0.naam != g.map }.prefix(3))) { f in Button { m.verplaats([g.id], naar: f.id); klaar(.map) } label: { kleurnaam(f.kort, f.naam, true) }.buttonStyle(Paneelknop()).help(f.naam) }
            Menu {
                ForEach(m.mappen) { f in Button(f.naam) { m.verplaats([g.id], naar: f.id); klaar(.map) } }
                Divider(); Button("Nieuwe map…") { nieuweMap = true }
            } label: { Text("Andere map") }.menuStyle(.button).buttonStyle(Paneelknop()).menuIndicator(.hidden).fixedSize()
            Button("Geen map") { if g.map != nil { m.verplaats([g.id], naar: nil) }; klaar(.map) }.buttonStyle(Paneelknop())
        }
    }
    private func kleurnaam(_ t: String, _ vol: String, _ teken: Bool) -> some View { HStack(spacing: 6) { if teken { Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(m.mapkleur(vol)) }; Text(t).lineLimit(1) } }

    /// Eerst wie de stem herkent, dan de genodigden, dan bekende namen.
    private func namen(_ p: Persoon) -> [String] {
        let er = Set(i.personen.filter(\.bekend).map { $0.naam.lowercased() }); var gehad = Set<String>()
        return ([m.voorstel(p)?.naam].compactMap { $0 } + i.aanwezigen.map(Namen.uitAdres) + m.bekendeNamen().prefix(4)).filter { !$0.isEmpty && !er.contains($0.lowercased()) && gehad.insert($0.lowercased()).inserted }.prefix(5).map { $0 }
    }
    @ViewBuilder private func spreker(_ p: Persoon) -> some View {
        if let f = p.fragmenten.max(by: { $0.eind - $0.start < $1.eind - $1.start }) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button { speler.speelt ? speler.stopFragment() : speler.speel(vanaf: f.start, tot: min(f.eind, f.start + 12)) } label: { Image(systemName: speler.speelt ? "stop.fill" : "play.fill").font(.system(size: 11)).frame(width: 10) }.buttonStyle(Paneelknop()).accessibilityLabel(speler.speelt ? "Stop" : "Luister naar \(p.naam)")
                Text(f.tekst).lineLimit(2).foregroundStyle(.secondary)
            }
        }
        let l = namen(p), zeker = m.voorstel(p)?.zeker == true
        Stroom {
            ForEach(Array(l.enumerated()), id: \.element) { n, x in Button(x) { m.noem(p, x); klaar(.spreker(p.id)) }.buttonStyle(Paneelknop(hoofd: n == 0 && zeker)) }
            TextField("Andere naam", text: $naam).textFieldStyle(.plain).padding(.horizontal, 12).frame(width: 150, height: 28).background(.primary.opacity(0.07), in: .capsule)
                .onSubmit { let t = naam.trimmingCharacters(in: .whitespaces); if !t.isEmpty { m.noem(p, t); klaar(.spreker(p.id)) } }
            Button("Weet ik niet") { klaar(.spreker(p.id)) }.buttonStyle(Paneelknop())
        }
    }
}
