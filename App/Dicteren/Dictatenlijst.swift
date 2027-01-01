import SwiftUI
import GesprekkenKit

/// De dictaten, los van de overleggen.
struct Dictatenlijst: View {
    @Environment(Model.self) private var m
    @Environment(Dicteerder.self) private var d
    private var lijst: [Dictaat] {
        let w = m.zoektekst.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(separator: " ")
        return w.isEmpty ? m.dictaten : m.dictaten.filter { x in let t = x.tekst.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil); return w.allSatisfy { t.contains($0) } }
    }
    private func dagen(_ l: [Dictaat]) -> [(String, [Dictaat])] { var uit: [(String, [Dictaat])] = []; for x in l { let n = dagnaam(x.op); if uit.last?.0 == n { uit[uit.count - 1].1.append(x) } else { uit.append((n, [x])) } }; return uit }
    var body: some View {
        @Bindable var m = m
        let l = lijst
        if l.isEmpty {
            if m.dictaten.isEmpty {
                ContentUnavailableView { Label("Nog geen dictaten", systemImage: "text.cursor") } description: { Text(d.aan ? (d.dagen == Bewaartermijn.niet ? "Dictaten worden nu niet bewaard." : "Zet je cursor in een tekst, houd \(d.combinatie.naam) ingedrukt en praat.") : "Dicteren staat nog uit.") } actions: { NaarInstelling("Instellingen…", .dicteren) }
            } else { ContentUnavailableView.search(text: m.zoektekst) }
        } else {
            List(selection: $m.dictaatkeuze) {
                ForEach(dagen(l), id: \.0) { n, r in
                    Section { ForEach(r) { x in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(x.tekst).lineLimit(2).font(.system(size: 14))
                            HStack { Text(x.bron == "wispr" ? "Wispr Flow" : x.app).lineLimit(1); Spacer(); Text(kloktijd(x.op)).monospacedDigit() }.font(.callout).foregroundStyle(.secondary)
                        }.padding(.vertical, 6).rustig(m.dictaatkeuze.contains(x.id)).tag(x.id)
                    } } header: { Text(n).font(.callout.weight(.medium)).foregroundStyle(.secondary) }
                }
            }
            .listStyle(.inset).background(RustigeLijst())
            .contextMenu(forSelectionType: String.self) { s in if !s.isEmpty { if s.count == 1 { Button("Kopieer tekst") { kopieer(s) } }; Button("Verwijder", role: .destructive) { m.wis(dictaten: s) } } }
            .onDeleteCommand { m.wis(dictaten: m.dictaatkeuze) }
            .onCopyCommand { [NSItemProvider(object: tekst(m.dictaatkeuze) as NSString)] }
        }
    }
    private func tekst(_ s: Set<String>) -> String { m.dictaten.filter { s.contains($0.id) }.reversed().map(\.tekst).joined(separator: "\n\n") }
    private func kopieer(_ s: Set<String>) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tekst(s), forType: .string) }
}

struct Dictaatdetail: View {
    @Environment(Model.self) private var m
    let d: Dictaat
    @State private var tekst = ""
    @State private var gehoord = Self.proefOpen
    #if DEBUG
    private static var proefOpen: Bool { Proef.argument("-gehoord") != nil }
    #else
    private static let proefOpen = false
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) { Text("\(dagnaam(d.op)), \(kloktijd(d.op))").font(.title2.weight(.semibold)); Text([d.bron == "wispr" ? "Uit Wispr Flow" : d.app.isEmpty ? "" : "In \(d.app)", d.duur > 0 ? Tijd.duur(d.duur) : ""].filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(.secondary) }
                Spacer()
                Button("Kopieer") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tekst, forType: .string) }
                Button("Verwijder", systemImage: "trash") { m.wis(dictaten: [d.id]) }.labelStyle(.iconOnly).help("Verwijder")
            }
            TextEditor(text: $tekst).font(.system(size: 15)).lineSpacing(5).scrollContentBackground(.hidden).scrollIndicators(.never).padding(10).background(Huis.vlak, in: .rect(cornerRadius: 10)).frame(maxHeight: .infinity)
            HStack {
                if !d.gehoord.isEmpty, d.gehoord != d.tekst { Button(gehoord ? "Verberg wat ik verstond" : "Wat ik verstond") { withAnimation(Veer.vlot) { gehoord.toggle() } } }
                Spacer()
                if tekst != d.tekst { Button("Herstel") { tekst = d.tekst }; Button("Bewaar") { m.verbeter(d, tekst) }.buttonStyle(.borderedProminent).keyboardShortcut("s") }
            }
            if gehoord { ScrollView { Text(d.gehoord).textSelection(.enabled).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 110) }
        }
        .padding(28).frame(maxWidth: 760).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Huis.papier)
        .onAppear { tekst = d.tekst }.onChange(of: d.tekst) { tekst = d.tekst }
    }
}

/// Namen, afkortingen en vaktermen die altijd goed gespeld moeten worden.
struct Woordenscherm: View {
    @Environment(Model.self) private var m
    private var lijst: [Woordregel] { let z = m.zoektekst.lowercased(); return z.isEmpty ? m.woorden : m.woorden.filter { ([$0.woord] + $0.anders).contains { $0.lowercased().contains(z) } } }
    var body: some View {
        @Bindable var m = m
        VStack(spacing: 0) {
            if m.woorden.isEmpty {
                ContentUnavailableView { Label("Nog geen woorden", systemImage: "character.book.closed") } description: { Text("Zet hier namen, afkortingen en vaktermen in. Ze gelden voor dicteren en voor nieuwe transcripten.") } actions: { Button("Voeg woord toe") { m.nieuwWoord() }; NaarInstelling("Neem over uit Wispr Flow…", .importeren) }
            } else {
                List(selection: $m.woordkeuze) {
                    ForEach(lijst) { w in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(w.woord).lineLimit(1).font(.system(size: 14))
                            if !w.anders.isEmpty { Text((w.blok ? "Zeg: " : "Ook verstaan als: ") + w.anders.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        }.padding(.vertical, 5).rustig(m.woordkeuze == w.id).tag(w.id)
                    }
                }.listStyle(.inset).background(RustigeLijst()).onDeleteCommand { if let i = m.woordkeuze { m.wis(woord: i) } }
                    .contextMenu(forSelectionType: Int.self) { s in if let i = s.first { Button("Verwijder", role: .destructive) { m.wis(woord: i) } } }
            }
        }
        .toolbar { ToolbarItem { Button("Voeg woord toe", systemImage: "plus") { m.nieuwWoord() }.help("Voeg woord toe") } }
    }
}

struct Woorddetail: View {
    @Environment(Model.self) private var m
    let w: Woordregel
    @State private var woord = ""
    @State private var anders = ""
    @State private var fout: String?
    @FocusState private var focus: Bool
    private var nieuw: Woordregel { var n = w; n.woord = woord.trimmingCharacters(in: .whitespacesAndNewlines); n.anders = anders.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; return n }
    var body: some View {
        // In een schuifvlak: tekst met vaste hoogte rekt anders het hele venster op.
        ScrollView { formulier }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Huis.papier)
            .onAppear { woord = w.woord; anders = w.anders.joined(separator: "\n"); if w.id == 0 { focus = true } }
    }
    private var formulier: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(w.id == 0 ? "Nieuw woord" : w.blok ? "Tekstblok" : "Woord").font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 7) {
                Text(w.blok ? "Tekst die er komt te staan" : "Zo schrijf je het").fontWeight(.medium)
                if w.blok { veld($woord, 140) } else { TextField("Bijvoorbeeld een naam of afkorting", text: $woord).textFieldStyle(.roundedBorder).controlSize(.large).focused($focus).onSubmit(bewaar) }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(w.blok ? "Wat je daarvoor zegt" : "Ook vervangen").fontWeight(.medium)
                veld($anders, 90)
                Text(w.blok ? "Eén per regel. Werkt alleen bij dicteren." : "Hoeft niet. Eén per regel, zoals het nu verkeerd wordt geschreven. Dit wordt altijd vervangen, dus kies geen gewoon woord.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let fout { Label(fout, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Huis.accent) }
            HStack {
                if w.id != 0 { Button("Verwijder", role: .destructive) { m.wis(woord: w.id) } }
                Spacer(); Button("Bewaar", action: bewaar).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(nieuw.woord.isEmpty || nieuw == w)
            }
        }
        .padding(28).frame(maxWidth: 560).frame(maxWidth: .infinity)
    }
    private func veld(_ t: Binding<String>, _ h: CGFloat) -> some View { TextEditor(text: t).font(.body).scrollContentBackground(.hidden).scrollIndicators(.never).padding(8).frame(height: h).background(Huis.vlak, in: .rect(cornerRadius: 8)) }
    private func bewaar() { do { try m.zet(woord: nieuw); fout = nil } catch { fout = error.localizedDescription } }
}

/// Na een verbetering: moet dit woord in de lijst?
struct Woordvraag: ViewModifier {
    @Environment(Model.self) private var m
    func body(content: Content) -> some View {
        content.alert(m.woordvragen.first.map { "\u{201C}\($0.woord)\u{201D} in de woordenlijst zetten?" } ?? "", isPresented: .init(get: { !m.woordvragen.isEmpty }, set: { _ in }), presenting: m.woordvragen.first) { v in
            Button("Zet in de lijst") { m.antwoord(v, ja: true) }
            // Een gewoon woord vervangen we niet ongevraagd overal.
            if m.alledaags(v.hoorde) { Button("Vervang \u{201C}\(v.hoorde)\u{201D} altijd") { m.antwoord(v, ja: true, altijd: true) } }
            Button("Niet nu", role: .cancel) { m.antwoord(v, ja: false) }
        } message: { v in Text("Je maakte dit van \u{201C}\(v.hoorde)\u{201D}. Met het woord in de lijst schrijft de app het voortaan goed, ook in nieuwe transcripten.") }
    }
}
