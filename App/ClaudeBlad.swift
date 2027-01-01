import SwiftUI
import GesprekkenKit

extension Claudetoegang.Stand {
    var naam: String { switch self { case .uit: "Uit"; case .lezen: "Alleen lezen"; case .ordenen: "Lezen en ordenen" } }
    var uitleg: String {
        switch self {
        case .uit: "Claude kan niets zien en niets wijzigen."
        case .lezen: "Claude kan zoeken en lezen, en niets wijzigen."
        case .ordenen: "Claude kan ook mappen maken, gesprekken indelen, titels aanpassen, onbekende sprekers een naam geven, een notule toevoegen en acties bijwerken. Je eigen notities en het transcript blijven zoals ze zijn. Verwijderen, audio exporteren en instellingen wijzigen kan Claude nooit."
        }
    }
}

/// De drie standen in het menu Kluis. Van uit naar aan opent ook het tabblad, want daar staat wat er dan naar Anthropic gaat.
struct Claudemenu: View {
    @Environment(\.openSettings) private var open
    let m: Model
    private func naar() { UserDefaults.standard.set(Insteltab.claude.rawValue, forKey: "insteltab"); NSApp.activate(); open() }
    var body: some View {
        let nu = m.claude.stand
        Menu("Claude") {
            Picker("Claude", selection: .init(get: { nu }, set: { s in let eerst = m.claude.stand == .uit; m.zetStand(s); if eerst, s != .uit { naar() } })) {
                ForEach(Claudetoegang.Stand.allCases, id: \.self) { Text($0.naam).tag($0) }
            }.pickerStyle(.inline).labelsHidden().disabled(!m.isOpen)
            Button("Mappen en logboek…", action: naar)
        }
    }
}

/// Wat Claude mag, in welke mappen, en wat Claude deed.
struct ClaudeInstelling: View {
    @Environment(Model.self) private var m
    @State private var terug: Claudereeks?
    @State private var uitkomst: String?
    private func mag(_ id: Int) -> Binding<Bool> { .init(get: { !m.claude.dicht.contains(id) }, set: { aan in var c = m.claude; if aan { c.dicht.remove(id) } else { c.dicht.insert(id) }; m.zetClaude(c) }) }
    private var groepen: [(String?, [GesprekkenKit.Map])] {
        var uit: [(String?, [GesprekkenKit.Map])] = []
        for f in m.mappen { if let k = uit.firstIndex(where: { $0.0 == f.groep }) { uit[k].1.append(f) } else { uit.append((f.groep, [f])) } }
        return uit.sorted { $0.0 == nil && $1.0 != nil }
    }
    var body: some View {
        Form {
            Section {
                Picker("Claude mag", selection: .init(get: { m.claude.stand }, set: { m.zetStand($0) })) { ForEach(Claudetoegang.Stand.allCases, id: \.self) { Text($0.naam).tag($0) } }.pickerStyle(.segmented).controlSize(.regular)
                Text(m.claude.stand.uitleg).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } footer: { Text("Wat Claude opvraagt, gaat naar Anthropic om je vraag te beantwoorden. De rest blijft op deze Mac. Is Manollo op slot, dan vraagt de app je eerst om te ontgrendelen.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            if m.claude.aan {
                Section {
                    Toggle(isOn: .init(get: { m.claude.dictaten }, set: { var c = m.claude; c.dictaten = $0; m.zetClaude(c) })) { Text("Dictaten"); Text("Claude mag dan ook lezen wat je dicteerde.") }
                }
            }
            Verbindingsdeel()
            if m.claude.aan || !m.reeksen.isEmpty {
                Section("Gewijzigd door Claude") {
                    if m.reeksen.isEmpty { Text("Claude heeft nog niets gewijzigd.").foregroundStyle(.secondary) }
                    ForEach(m.reeksen) { r in Reeksrij(r: r) { terug = r } }
                }
            }
            if m.claude.aan {
                ForEach(groepen, id: \.0) { n, l in
                    Section(n ?? "Mappen die Claude mag zien") {
                        if n != nil, l.count > 1 { Toggle("Heel \(n!)", isOn: .init(get: { l.allSatisfy { !m.claude.dicht.contains($0.id) } }, set: { aan in var c = m.claude; for f in l { if aan { c.dicht.remove(f.id) } else { c.dicht.insert(f.id) } }; m.zetClaude(c) })).fontWeight(.medium) }
                        ForEach(l) { f in Toggle(n == nil ? f.naam : f.kort, isOn: mag(f.id)) }
                        if n == nil { Toggle("Zonder map", isOn: .init(get: { !m.claude.zonderMapDicht }, set: { var c = m.claude; c.zonderMapDicht = !$0; m.zetClaude(c) })) }
                    }
                }
                Section("Laatste vragen van Claude") {
                    if m.lezingen.isEmpty { Text("Claude heeft nog niets gevraagd.").foregroundStyle(.secondary) }
                    ForEach(m.lezingen.prefix(12), id: \.self) { l in LabeledContent(l.wat) { Text("\(dagnaam(l.op)), \(kloktijd(l.op))").monospacedDigit() }.lineLimit(1) }
                }
            }
        }
        .formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
        .confirmationDialog("Alles van deze opdracht terugdraaien?", isPresented: .init(get: { terug != nil }, set: { if !$0 { terug = nil } }), presenting: terug) { r in
            Button("Draai terug") { uitkomst = m.draaiTerug(r) }
        } message: { r in Text("\(r.actief == 1 ? "1 wijziging gaat" : "\(r.actief) wijzigingen gaan") terug naar hoe het was. Wat daarna nog is veranderd, blijft staan.") }
        .alert("Teruggedraaid", isPresented: .init(get: { uitkomst != nil }, set: { if !$0 { uitkomst = nil } })) { Button("Oké") {} } message: { Text(uitkomst ?? "") }
    }
}

/// Of Claude verbonden is, wat er mist, en de knop die dat oplost.
private struct Verbindingsdeel: View {
    @Environment(Model.self) private var m
    @State private var bericht: String?
    @State private var gekopieerd = false
    var body: some View {
        // Of Claude open is, meldt macOS niet vanzelf aan dit venster.
        TimelineView(.periodic(from: .now, by: 3)) { _ in
            let v = m.verbinding
            Group {
                rij("Claude-app", v.app, bericht)
                Divider().padding(.vertical, 4)
                rij("Claude Code", v.code, gekopieerd ? "Gekopieerd. Plak de opdracht in Terminal en druk op Return." : nil)
                Divider().padding(.vertical, 4)
                HStack {
                    if m.verbindingBezig { ProgressView().controlSize(.small); Text("Controleren").foregroundStyle(.secondary) }
                    Spacer()
                    Button("Bewaar extensie…") { do { try Claudeapp.bewaar() } catch { bericht = error.localizedDescription } }.help("Voor als de knop Installeer niet werkt. In Claude: Instellingen, Extensies, Geavanceerd, Extensie installeren.")
                    Button("Controleer opnieuw") { bericht = nil; gekopieerd = false; Task { await m.controleerVerbinding() } }.disabled(m.verbindingBezig)
                }
            }
        }
        .onChange(of: m.verbonden) { bericht = nil }
    }
    private func rij(_ naam: String, _ r: Verbindingscontrole.Regel, _ bericht: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: r.uitkomst == .goed ? "checkmark.circle.fill" : r.uitkomst == .letop ? "exclamationmark.circle.fill" : "circle.dashed").font(.title3)
                .foregroundStyle(r.uitkomst == .goed ? AnyShapeStyle(.green) : r.uitkomst == .letop ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).accessibilityLabel(r.uitkomst == .goed ? "Werkt" : r.uitkomst == .letop ? "Let op" : "Niet verbonden")
            VStack(alignment: .leading, spacing: 2) { Text(naam).font(.body); Text(bericht ?? r.tekst).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 12)
            switch r.doe {
            case .installeer: Button("Installeer") { Task { do { try await Claudeapp.installeer(); self.bericht = "Claude vraagt nu of je de extensie wilt installeren. Kies daar Installeren." } catch { self.bericht = error.localizedDescription } } }
            case .kopieer: Button("Kopieer opdracht") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Claudeapp.opdracht, forType: .string); gekopieerd = true }
            case .niets: EmptyView()
            }
        }
    }
}

/// Eén opdracht aan Claude. Uitgeklapt zie je per stap hoe het was en hoe het werd.
private struct Reeksrij: View {
    let r: Claudereeks, draai: () -> Void
    @State private var open = false
    #if DEBUG
    init(r: Claudereeks, draai: @escaping () -> Void) { self.r = r; self.draai = draai; _open = State(initialValue: Proef.argument("-uitgeklapt") != nil) }
    #endif
    private var tel: String { r.stappen.count == 1 ? "1 wijziging" : "\(r.stappen.count) wijzigingen" }
    private func regel(_ w: Claudewijziging) -> String { w.oud.isEmpty ? w.nieuw : "Van \(w.oud) naar \(w.nieuw)" }
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            ForEach(r.stappen) { w in
                LabeledContent {
                    switch w.stand { case .actief: EmptyView(); case .terug: Text("Teruggedraaid"); case .gebleven: Text("Gebleven").help("Hier is daarna nog iets aan veranderd.") }
                } label: { Text(w.wat).lineLimit(1).help(w.wat); Text(regel(w)).lineLimit(3) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) { Text(r.naam).font(.body).lineLimit(1).help(r.naam); Text("\(tel), \(dagnaam(r.op).lowercased()) \(kloktijd(r.op))").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                if r.actief > 0 { Button("Draai terug…", action: draai) } else { Text("Teruggedraaid").foregroundStyle(.secondary) }
            }
        }
    }
}
