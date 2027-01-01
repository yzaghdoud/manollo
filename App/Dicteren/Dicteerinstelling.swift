import AVFoundation
import SwiftUI
import GesprekkenKit

struct Dicteerinstelling: View {
    @Environment(Model.self) private var m
    @Environment(Dicteerder.self) private var d
    @Environment(\.openWindow) private var open
    @State private var mag = (mic: false, tekst: Plaatser.Bereik.geen, klembord: false, toets: false)
    @State private var korter: Int?
    private func kijk() { mag = (AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, Plaatser.bereik, Plaatser.magKlembord, Sneltoets.magLuisteren) }
    private static func privacy(_ p: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(p)")!) }
    private func termijn(_ n: Int) -> String { switch n { case Bewaartermijn.niet: "Niet bewaren"; case Bewaartermijn.altijd: "Altijd"; case 1: "1 dag"; case 365: "1 jaar"; default: "\(n) dagen" } }
    /// Hoeveel eigen dictaten er bij deze termijn meteen verdwijnen.
    private func verdwijnt(_ n: Int) -> Int { n < 0 ? 0 : m.dictaten.filter { $0.bron == "zelf" && $0.op < Date.now.addingTimeInterval(-Double(n) * 86400) }.count }
    var body: some View {
        @Bindable var d = d
        Form {
            Section {
                Toggle(isOn: $d.aan) { Text("Dicteren"); Text("Houd de toets ingedrukt, praat en laat los. Twee keer tikken zet het vast, met nog een tik ben je klaar. Escape breekt af.") }
                if d.aan {
                    Picker("Toets", selection: $d.combinatie.soort) { Text("Eigen combinatie").tag(Dicteertoets.Soort.combinatie); Text("Rechter Option").tag(Dicteertoets.Soort.rechterOption); Text("Rechter Command").tag(Dicteertoets.Soort.rechterCommand); Text("Fn of wereldbol").tag(Dicteertoets.Soort.fn) }
                    if !d.combinatie.los { LabeledContent("Combinatie") { Toetskiezer() } }
                    if d.combinatie.los, !mag.toets {
                        LabeledContent { Button("Sta toe…") { CGRequestListenEventAccess(); Self.privacy("Privacy_ListenEvent") } } label: { Text("Deze toets werkt nog niet"); Text("Voor één losse toets moet macOS de app toestaan mee te luisteren met je toetsenbord. De app let alleen op deze toets. Met een combinatie is dit niet nodig.") }
                    } else if !d.toetsWerkt, !d.kiestToets { Label("Een andere app gebruikt deze toets al. Kies een andere.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Huis.accent) }
                    if d.combinatie.soort == .fn { Text("Zet bij Systeeminstellingen, Toetsenbord de wereldboltoets op Niets doen. Anders reageert macOS zelf ook.").font(.callout).foregroundStyle(.secondary) }
                }
            }
            if d.aan {
                Section("Toestemming van macOS") {
                    recht("Microfoon", "Om je te horen.", mag.mic) { if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { Task { _ = await AVCaptureDevice.requestAccess(for: .audio); kijk() } } else { Self.privacy("Privacy_Microphone") } }
                    LabeledContent { Button(Plaatser.perApp ? "Kies apps…" : mag.tekst == .geen ? "Sta toe…" : "Bekijk…") { Plaatser.perApp || mag.tekst != .geen ? Plaatser.openLijst() : Plaatser.vraagToestemming() } } label: { Text("Tekst in andere apps zetten"); Text(tekstuitleg) }
                    recht("Klembord teruggeven", "Dan plakt de app, en zet daarna terug wat je had gekopieerd. Zonder dit typt de app, en blijft je klembord met rust.", mag.klembord) { if NSPasteboard.general.accessBehavior == .default { Plaatser.vraagKlembord() } else { Self.privacy("Privacy_Pasteboard") } }
                }
                Section {
                    Toggle(isOn: $d.schoon) { Text("Opschonen"); Text("Haalt \u{201C}eh\u{201D} en herhalingen weg. De rest blijft zoals je het zei.") }
                    LabeledContent { Button("Open…") { NSApp.activate(); open(id: "hoofd"); m.zoektekst = ""; m.keuze = .woorden }.disabled(!m.isOpen) } label: { Text("Woordenlijst"); Text(m.isOpen ? (m.woorden.isEmpty ? "Nog leeg. Zet er namen en afkortingen in." : m.woorden.count == 1 ? "1 woord" : "\(m.woorden.count) woorden") : "Ontgrendel Manollo om de lijst te bekijken. Hij werkt wel.") }
                }
                Section {
                    Picker("Bewaar dictaten", selection: .init(get: { d.dagen }, set: { n in if verdwijnt(n) > 0 { korter = n } else { d.dagen = n; m.ruimDictaten() } })) { ForEach(Bewaartermijn.keuzes, id: \.self) { Text(termijn($0)).tag($0) } }.disabled(!m.isOpen)
                } footer: { Text("Dictaten staan versleuteld in je kluis, los van je overleggen. Je spraak wordt nooit bewaard. Alles blijft op deze Mac en werkt zonder internet.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .formStyle(.grouped)
        .task { while !Task.isCancelled { let was = mag.toets; kijk(); if mag.toets != was { d.zetToets() }; try? await Task.sleep(for: .seconds(1)) } }
        .confirmationDialog(korter.map { let n = verdwijnt($0); return n == 1 ? "1 dictaat verwijderen?" : "\(n) dictaten verwijderen?" } ?? "", isPresented: .init(get: { korter != nil }, set: { if !$0 { korter = nil } }), presenting: korter) { n in Button("Verwijder", role: .destructive) { d.dagen = n; m.ruimDictaten() } } message: { _ in Text("Deze zijn ouder dan de termijn die je kiest. Dit kan niet ongedaan worden gemaakt.") }
    }
    private var tekstuitleg: String {
        switch (mag.tekst, Plaatser.perApp) {
        case (.geen, true): "Klik op Kies apps, daarna in de lijst op + en Manollo, en kies daar weer Kies apps. Zet de apps waarin je dicteert op Altijd. Zonder dit staat je tekst klaar om te kopiëren."
        case (.gekozen, _): "Staat aan voor de apps die jij koos. Dicteer je ook in een andere app, zet die er dan bij."
        case (.alles, true): "Staat aan voor je hele Mac. Dat is meer dan nodig. Je kunt het beperken tot de apps waarin je dicteert."
        case (.alles, false): "Staat aan."
        case (.geen, false): "Heet in macOS Toegankelijkheid. Zonder dit staat je tekst klaar om te kopiëren."
        }
    }
    private func recht(_ n: String, _ u: String, _ ok: Bool, _ doe: @escaping () -> Void) -> some View {
        LabeledContent { if ok { Label("Aan", systemImage: "checkmark").labelStyle(.titleAndIcon).foregroundStyle(.secondary) } else { Button("Sta toe…", action: doe) } } label: { Text(n); Text(u) }
    }
}

/// Klik, druk de toetsen in die je wilt, klaar.
private struct Toetskiezer: View {
    @Environment(Dicteerder.self) private var d
    @State private var oor: Any?
    @State private var mis = false
    var body: some View {
        HStack(spacing: 10) {
            if mis { Text("Gebruik ⌃, ⌥ of ⌘ erbij").foregroundStyle(.secondary) }
            Button { oor == nil ? begin() : klaar() } label: { Text(oor == nil ? d.combinatie.naam : "Druk de toetsen in…").monospacedDigit().frame(minWidth: 90) }.accessibilityLabel("Toetscombinatie \(d.combinatie.naam), klik om te wijzigen")
        }.onDisappear(perform: klaar)
    }
    private func begin() {
        d.kiestToets = true; mis = false
        oor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { klaar(); return nil }
            if let t = Dicteertoets.van(e) { d.combinatie = t; klaar() } else { mis = true }
            return nil
        }
    }
    private func klaar() { if let oor { NSEvent.removeMonitor(oor) }; oor = nil; mis = false; if d.kiestToets { d.kiestToets = false } }
}
