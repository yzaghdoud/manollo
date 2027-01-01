import SwiftUI
import GesprekkenKit

/// Wat er in de kluis nog ontbreekt, met de reden. De aantallen zijn te kopiëren zonder titels.
struct ControleBlad: View {
    @Environment(Model.self) private var m
    @Environment(\.dismiss) private var weg
    private enum Toon: Hashable { case mist, een(Gemis), alles }
    @State private var r: [Controleregel] = []
    @State private var toon = Toon.mist
    @State private var gekozen: String?
    @State private var gekopieerd = false
    private var mist: [Controleregel] { r.filter { !$0.gemis.isEmpty } }
    private var zichtbaar: [Controleregel] { switch toon { case .mist: mist; case .een(let g): r.filter { $0.gemis.contains(g) }; case .alles: r } }

    var body: some View {
        let mist = mist, lijst = zichtbaar
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Controle van het archief").font(.title2.weight(.semibold))
                Text("\(r.count - mist.count) van \(r.count) gesprekken compleet").foregroundStyle(.secondary)
            }
            HStack {
                Picker("Toon", selection: $toon) {
                    Text("Alles wat mist (\(mist.count))").tag(Toon.mist)
                    Divider()
                    ForEach(Gemis.allCases, id: \.self) { g in let n = mist.filter { $0.gemis.contains(g) }.count; if n > 0 || toon == .een(g) { Text("\(g.naam) (\(n))").tag(Toon.een(g)) } }
                    Divider()
                    Text("Alle gesprekken (\(r.count))").tag(Toon.alles)
                }.labelsHidden().fixedSize()
                Spacer()
                Button(gekopieerd ? "Gekopieerd" : "Kopieer aantallen", systemImage: gekopieerd ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.overzicht(), forType: .string); gekopieerd = true
                }.help("Alleen aantallen en periodes, zonder titels of namen")
            }
            Table(lijst, selection: $gekozen) {
                TableColumn("Gesprek") { Text($0.titel).lineLimit(1).help($0.titel) }.width(min: 170, ideal: 250)
                TableColumn("Datum") { Text($0.start.formatted(Date.FormatStyle(locale: Locale(identifier: "nl_NL")).day().month().year())) }.width(90)
                TableColumn("Duur") { Text(Tijd.kort($0.duur)).monospacedDigit() }.width(56)
                TableColumn("Audio") { Text($0.heeftAudio ? $0.audioDuur.map(Tijd.kort) ?? "Aanwezig" : "Geen").monospacedDigit() }.width(64)
                TableColumn("Wat mist") { x in let t = x.uitleg; Text(t.isEmpty ? "Niets" : t).foregroundStyle(t.isEmpty ? .secondary : .primary).lineLimit(1).help(t) }.width(min: 220, ideal: 290)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let x = r.first(where: { ids.contains($0.id) }) { Button("Open gesprek") { open(x) }; if let u = krisp(x) { Button("Bekijk in Krisp") { NSWorkspace.shared.open(u) } } }
            } primaryAction: { ids in if let x = r.first(where: { ids.contains($0.id) }) { open(x) } }
            .overlay { if lijst.isEmpty { ContentUnavailableView("Er mist niets", systemImage: "checkmark.circle") } }
            HStack {
                let x = r.first { $0.id == gekozen }
                Button("Open gesprek") { if let x { open(x) } }.disabled(x == nil)
                Button("Bekijk in Krisp") { if let u = x.flatMap(krisp) { NSWorkspace.shared.open(u) } }.disabled(x.flatMap(krisp) == nil)
                Spacer()
                Button("Sluit") { weg() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 900, height: 580).onAppear { r = m.controle() }
        // Nieuwe gesprekken en net gemeten audio komen er vanzelf bij.
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); let n = m.controle(); if n.map(\.gemis) != r.map(\.gemis) { r = n; gekopieerd = false } } }
    }
    private func open(_ x: Controleregel) { m.gekozen = x.id; weg() }
    private func krisp(_ x: Controleregel) -> URL? { x.url.flatMap { u in u.scheme == "https" && (u.host == "krisp.ai" || u.host?.hasSuffix(".krisp.ai") == true) ? u : nil } }
}
