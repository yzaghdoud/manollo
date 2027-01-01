import SwiftUI
import GesprekkenKit

struct Importinstelling: View {
    @Environment(Model.self) private var m
    var body: some View {
        Form {
            ForEach(Online.allCases) { Bronblok(b: $0) }
            Wisprblok()
            Section {} footer: { Text("Gesprekken komen versleuteld in je kluis. Bij de bron verandert niets. Alleen dit onderdeel gebruikt internet, en alleen voor Krisp en Granola.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }.formStyle(.grouped)
    }
}

private struct Bronblok: View {
    @Environment(Model.self) private var m
    @Environment(Importeur.self) private var i
    let b: Online
    private var uitleg: String { b == .krisp ? "Audio, transcript, notities, acties en mappen." : "Transcript en notities. Granola bewaart geen audio. Met een gratis account krijg je alleen de laatste 30 dagen, zonder transcript." }
    private var verbonden: Bool { i.verbonden.contains(b) }
    var body: some View {
        Section {
            LabeledContent {
                if i.inloggen == b { HStack(spacing: 8) { ProgressView().controlSize(.small); Button("Annuleer") { i.stop() } } }
                else if i.bezig == b { Button("Stop") { i.stop() } }
                else if verbonden { Button("Haal op") { i.haal(b) }.disabled(i.druk || !m.isOpen) }
                else { Button("Verbind…") { i.verbind(b) }.disabled(i.druk || !m.isOpen) }
            } label: {
                Text(b.naam).fontWeight(.medium)
                Text(i.inloggen == b ? "Log in je browser in en geef toegang. Alleen lezen is genoeg." : stand)
            }
            if i.bezig == b {
                VStack(alignment: .leading, spacing: 6) { if let d = i.deel { ProgressView(value: d) } else { ProgressView().progressViewStyle(.linear) }; Text(i.stap).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
            }
            if let f = i.fout[b] { Label(f, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) }
            if let l = i.mislukt[b], !l.isEmpty, i.bezig != b {
                DisclosureGroup(l.count == 1 ? "1 gesprek lukte niet" : "\(l.count) gesprekken lukten niet") { ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(l) { x in VStack(alignment: .leading, spacing: 1) { Text(x.titel).lineLimit(1); Text(x.reden).font(.callout).foregroundStyle(.secondary) } } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: min(CGFloat(l.count) * 42, 150)) }
            }
            if verbonden {
                Toggle(isOn: .init(get: { !i.uit.contains(b.rawValue) }, set: { i.zetWekelijks(b, $0) })) { Text("Elke vrijdag om 17:00 ophalen"); Text("Is de app dan dicht of vergrendeld, dan gebeurt het zodra je hem ontgrendelt.") }
                LabeledContent("Aanmelding") { Button("Verbreek") { i.verbreek(b) }.disabled(i.bezig == b) }
            }
        }
    }
    private var stand: String {
        if let u = i.uitkomst[b] { return u }
        guard verbonden else { return m.isOpen ? uitleg : "Ontgrendel Manollo om te verbinden." }
        if let g = i.ronde[b]?.gelukt { return "Laatst opgehaald: \(dagnaam(g).lowercased()), \(kloktijd(g))." }
        return "Verbonden. " + uitleg
    }
}

/// Wispr Flow bewaart alles op deze Mac. Het transcript van een overleg kopieer je daar zelf.
private struct Wisprblok: View {
    @Environment(Model.self) private var m
    @Environment(Importeur.self) private var i
    @State private var vondst: Wispr.Vondst?
    @State private var overleggen = true
    @State private var dictaten = true
    @State private var woorden = true
    /// Na afloop: wat er is overgenomen en wat niet.
    @State private var verslag: [(String, Bool)] = []
    @State private var uitkomst: String?
    @State private var fout: String?
    @State private var bezig = false
    @State private var plakken: Pakket?
    private struct Blad: Identifiable { let id: String; let p: Pakket }
    var body: some View {
        Section {
            LabeledContent { Button(vondst == nil ? "Kies map…" : "Kijk opnieuw…") { kies() }.disabled(!m.isOpen || bezig) } label: {
                Text("Wispr Flow").fontWeight(.medium); Text(uitkomst ?? "Overleggen met notities en samenvatting, je dictaten en je woordenlijst. Alles wordt van deze Mac gelezen.")
            }
            if let v = vondst {
                Toggle(aantal(v.overleggen.count, "overleg", "overleggen"), isOn: $overleggen).disabled(v.overleggen.isEmpty)
                Toggle(isOn: $dictaten) { Text(aantal(v.dictaten.count, "dictaat", "dictaten")); Text("Komt bij Dictaten te staan, los van je overleggen. Blijft staan tot je het zelf verwijdert.") }.disabled(v.dictaten.isEmpty)
                Toggle(aantal(v.woorden.count, "woord of tekstblok", "woorden en tekstblokken"), isOn: $woorden).disabled(v.woorden.isEmpty)
                LabeledContent("") { Button("Zet in je kluis") { zet(v) }.disabled(bezig || !m.isOpen || (overleggen ? v.overleggen.count : 0) + (dictaten ? v.dictaten.count : 0) + (woorden ? v.woorden.count : 0) == 0) }
            }
            if !verslag.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(verslag.indices, id: \.self) { n in
                        if !verslag[n].1, n == 0 || verslag[n - 1].1 { Text("Niet overgenomen").fontWeight(.medium).padding(.top, n == 0 ? 0 : 6) }
                        Label { Text(verslag[n].0).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: verslag[n].1 ? "checkmark" : "minus").foregroundStyle(verslag[n].1 ? AnyShapeStyle(Huis.accent) : AnyShapeStyle(.secondary)).frame(width: 16) }
                    }
                }.padding(.vertical, 2)
            }
            LabeledContent { Button("Plak overleg") { plak() }.disabled(!m.isOpen) } label: { Text("Overleg met transcript"); Text("Kies in Wispr Flow bij het overleg de drie puntjes en Copy as Markdown. Klik daarna hier.") }
            if let fout { Label(fout, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Huis.accent).fixedSize(horizontal: false, vertical: true) }
        }
        .sheet(item: .init(get: { plakken.map { Blad(id: $0.bronId, p: $0) } }, set: { if $0 == nil { plakken = nil } })) { b in Plakblad(p: b.p) { lever([$0]) } }
        .onChange(of: m.isOpen) { if !m.isOpen { vondst = nil; plakken = nil } }
    }
    private func aantal(_ n: Int, _ een: String, _ meer: String) -> String { n == 0 ? "Geen \(meer)" : n == 1 ? "1 \(een)" : "\(n) \(meer)" }
    private func kies() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Lees"; p.message = "Kies de map Wispr Flow. Die staat al klaar: klik op Lees."
        let thuis = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "/"
        p.directoryURL = URL(fileURLWithPath: thuis + "/Library/Application Support/Wispr Flow", isDirectory: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        bezig = true; fout = nil; uitkomst = nil; verslag = []
        Task {
            do { let v = try await Task.detached { try Wispr.lees(u) }.value; vondst = v; overleggen = !v.overleggen.isEmpty; dictaten = !v.dictaten.isEmpty; woorden = !v.woorden.isEmpty; if v.overleggen.isEmpty, v.dictaten.isEmpty, v.woorden.isEmpty { uitkomst = "Er staat nog niets in Wispr Flow op deze Mac." } } catch { fout = error.localizedDescription }
            bezig = false
        }
    }
    private func zet(_ v: Wispr.Vondst) { fout = nil; do { verslag = try m.neemOver(v, overleggen: overleggen, dictaten: dictaten, woorden: woorden); uitkomst = nil; vondst = nil } catch { fout = error.localizedDescription } }
    private func lever(_ l: [Pakket]) { fout = nil; do { let n = try i.leverIn(l); uitkomst = n == 0 ? "Alles was al binnen." : n == 1 ? "1 gesprek in je kluis gezet." : "\(n) gesprekken in je kluis gezet." } catch { fout = error.localizedDescription } }
    private func plak() {
        fout = nil; uitkomst = nil
        do {
            var p = try Wispr.markdown(NSPasteboard.general.string(forType: .string) ?? "")
            if let id = try m.archief?.zelfdeUitWispr(p.titel) { p.bronId = id; lever([p]); uitkomst = "Het transcript is toegevoegd aan het overleg." } else { plakken = p }
        } catch { fout = error.localizedDescription }
    }
}
/// In de gekopieerde tekst staat geen datum.
private struct Plakblad: View {
    @Environment(\.dismiss) private var weg
    let p: Pakket, zet: (Pakket) -> Void
    @State private var op = Date.now
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wanneer was dit overleg?").font(.title2.weight(.semibold))
            Text(p.titel).lineLimit(2).foregroundStyle(.secondary)
            DatePicker("Datum en tijd", selection: $op, in: ...Date.now)
            HStack { Spacer(); Button("Annuleer", role: .cancel) { weg() }.keyboardShortcut(.cancelAction); Button("Zet in je kluis") { var q = p; q.start = op; zet(q); weg() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }.padding(26).frame(width: 400)
    }
}
