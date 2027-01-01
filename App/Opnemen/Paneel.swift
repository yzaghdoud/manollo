import SwiftUI
import GesprekkenKit

/// Het venstertje rechtsboven met de vraag of je wilt opnemen. Zodra de opname loopt is er niets meer te zien: geen venster, geen teller, geen ander icoon.
@MainActor final class Paneelbaas {
    private var p: NSPanel?
    private let o: Opnemer
    init(_ o: Opnemer) { self.o = o; volg() }
    private func volg() {
        withObservationTracking { _ = o.staat } onChange: { [weak self] in Task { @MainActor in self?.toon(); self?.volg() } }
    }
    private func toon() {
        guard case .vraag = o.staat else { p?.orderOut(nil); return }
        if p == nil {
            let n = NSPanel(contentRect: .init(x: 0, y: 0, width: 360, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            n.level = .floating; n.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; n.isOpaque = false; n.backgroundColor = .clear; n.hasShadow = false
            n.isMovableByWindowBackground = true; n.hidesOnDeactivate = false; n.sharingType = .none; n.becomesKeyOnlyIfNeeded = true
            #if DEBUG
            if !ProcessInfo.processInfo.arguments.contains("-geheim") { n.sharingType = .readOnly } // Anders is het venster niet te controleren.
            #endif
            let h = NSHostingController(rootView: Paneel().environment(o).tint(Huis.accent).environment(\.locale, Locale(identifier: "nl_NL"))); h.sizingOptions = .preferredContentSize
            n.contentViewController = h; p = n
            if let s = NSScreen.main?.visibleFrame { n.layoutIfNeeded(); n.setFrameTopLeftPoint(.init(x: s.maxX - 360 - 16, y: s.maxY - 12)) }
        }
        p?.orderFrontRegardless()
    }
}

struct Paneel: View {
    @Environment(Opnemer.self) private var o
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch o.staat {
            case .vraag(let b):
                HStack(spacing: 10) { Appteken(id: b); VStack(alignment: .leading, spacing: 1) { Text("Gesprek in \(Opnemer.naam(b))").fontWeight(.semibold); Text("Wil je dit opnemen?").foregroundStyle(.primary.opacity(0.68)) } }
                HStack(spacing: 8) {
                    Button("Neem op") { o.begin(app: b) }.buttonStyle(Paneelknop(hoofd: true))
                    Button("Niet nu") { o.nietNu() }.buttonStyle(Paneelknop())
                    Spacer()
                    Menu { Button("Altijd opnemen bij \(Opnemer.naam(b))") { o.zetAltijd(b, true); o.begin(app: b) }; Button("Niet meer vragen bij \(Opnemer.naam(b))") { o.zetNooit(b, true) } } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(Paneelknop()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Meer keuzes")
                }
            default: EmptyView()
            }
        }
        .padding(14).frame(width: 336, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 20)).padding(12)
    }
}

/// Eigen knoppen: macOS maakt gewone knoppen grijs zolang het venster niet actief is, en dit venster is dat nooit.
struct Paneelknop: ButtonStyle {
    var hoofd = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.fontWeight(hoofd ? .semibold : .medium).foregroundStyle(hoofd ? AnyShapeStyle(Color(light: 0xFFFFFF, dark: 0x1A0D08)) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12).frame(height: 28).background(hoofd ? AnyShapeStyle(Huis.accent) : AnyShapeStyle(.primary.opacity(0.1)), in: .capsule).contentShape(.capsule)
            .scaleEffect(c.isPressed ? 0.96 : 1).animation(Veer.vlot, value: c.isPressed)
    }
}

/// De bediening tijdens een opname. Alleen te zien als je zelf het paneel in de menubalk opent.
struct Lopend: View {
    @Environment(Opnemer.self) private var o
    @State private var weg = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: o.pauze ? "pause.fill" : "record.circle.fill").font(.title2).foregroundStyle(o.pauze ? Color.secondary : Huis.accent).symbolEffect(.pulse, isActive: !o.pauze)
            VStack(alignment: .leading, spacing: 1) {
                Text(o.titel).fontWeight(.semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(o.titel)
                Text(o.pauze ? "\(Tijd.kort(o.duur)), gepauzeerd" : Tijd.kort(o.duur)).monospacedDigit().font(.callout).foregroundStyle(.primary.opacity(0.68))
            }
            Spacer(minLength: 0)
            Button { o.zetPauze(!o.pauze) } label: { Image(systemName: o.pauze ? "play.fill" : "pause.fill").frame(width: 12) }.buttonStyle(Paneelknop()).help(o.pauze ? "Ga verder" : "Pauzeer").accessibilityLabel(o.pauze ? "Ga verder" : "Pauzeer")
            Button { o.stop() } label: { Image(systemName: "stop.fill").frame(width: 12) }.buttonStyle(Paneelknop(hoofd: true)).help("Stop en bewaar").accessibilityLabel("Stop en bewaar")
        }
        // De meters op een eigen rij: naast de knoppen is het paneel te smal.
        .padding(.bottom, o.pauze ? 0 : 26).overlay(alignment: .bottom) { if !o.pauze { HStack(spacing: 14) { Meter(naam: "Jij", v: o.luid.ik); Meter(naam: "Anderen", v: o.luid.anderen) }.font(.callout).foregroundStyle(.primary.opacity(0.68)).frame(height: 16) } }
        .contextMenu { Button("Gooi deze opname weg…", role: .destructive) { weg = true } }
        .confirmationDialog("Deze opname weggooien?", isPresented: $weg) { Button("Gooi weg", role: .destructive) { o.gooiWeg() } } message: { Text("Er wordt niets bewaard.") }
        if let t = o.melding {
            HStack(alignment: .firstTextBaseline) { Label(t, systemImage: "exclamationmark.triangle.fill").fixedSize(horizontal: false, vertical: true); Spacer(); Button("Instellingen") { Opnemer.openPrivacy() }.controlSize(.small) }.font(.callout)
        }
    }
}
private struct Meter: View {
    let naam: String, v: Double
    var body: some View {
        HStack(spacing: 6) {
            Text(naam).fixedSize()
            GeometryReader { g in Capsule().fill(.primary.opacity(0.18)).overlay(alignment: .leading) { Capsule().fill(.primary).frame(width: max(4, g.size.width * min(1, v))).opacity(v > 0.02 ? 1 : 0) } }.frame(height: 4).animation(.easeOut(duration: 0.3), value: v)
        }.frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(naam): \(v > 0.02 ? "geluid" : "stil")")
    }
}
private struct Appteken: View {
    let id: String
    var body: some View {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 34, height: 34) }
        else { Image(systemName: "waveform").font(.title2).frame(width: 34, height: 34) }
    }
}

/// Het paneel onder het icoon in de menubalk: alleen wat je tijdens je werk nodig hebt. De rest staat in Instellingen.
struct Menubalk: View {
    @Environment(Opnemer.self) private var o
    @Environment(Dicteerder.self) private var d
    @Environment(\.openWindow) private var open
    @Environment(\.openSettings) private var instellingen
    @Environment(\.dismiss) private var dicht
    var body: some View {
        @Bindable var o = o
        @Bindable var live = o.live
        VStack(alignment: .leading, spacing: 0) {
            if o.loopt { VStack(alignment: .leading, spacing: 10) { Lopend() }.padding(8) } else {
                HStack(spacing: 8) {
                    Opneemtegel("Online gesprek", "video.fill") { o.begin(); dicht() }
                    Opneemtegel("Aan tafel", "person.2.fill") { o.begin(tafel: true); dicht() }
                }
            }
            if let f = o.fout { Label(f, systemImage: "exclamationmark.triangle.fill").font(.callout).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 10) }
            else if case .klaar(_, let d) = o.staat { Label("\(Tijd.duur(d)) bewaard", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 10) }
            VStack(spacing: 0) {
                HStack {
                    Text("Bij een gesprek"); Spacer(minLength: 8)
                    Picker("Bij een gesprek", selection: $o.bijGesprek) { ForEach(Opnemer.Bijgesprek.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).tint(.secondary).fixedSize()
                }.frame(height: 30).padding(.leading, 8).padding(.trailing, 2)
                if o.live.aanwezig {
                    Toggle(isOn: $live.aan) { Text("Anderen horen je zonder ruis").frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.mini).frame(height: 30).padding(.horizontal, 8).help(o.live.fout ?? "Kies in Teams of Meet de microfoon Manollo")
                }
            }.padding(.top, 8)
            Divider().padding(.horizontal, 8).padding(.vertical, 6)
            if d.aan {
                HStack { Text("Dicteren"); Spacer(); Text(d.combinatie.naam).foregroundStyle(.secondary) }.frame(height: 26).padding(.horizontal, 8).help("Houd deze toets ingedrukt en praat.")
                if d.laatste != nil { Menuregel("Kopieer laatste dictaat") { d.kopieer(); dicht() } }
                Divider().padding(.horizontal, 8).padding(.vertical, 6)
            }
            Menuregel("Open Manollo") { NSApp.activate(); open(id: "hoofd"); dicht() }
            Menuregel("Instellingen…") { NSApp.activate(); instellingen(); dicht() }
            Menuregel("Stop Manollo") { NSApp.terminate(nil) }
        }
        .padding(10).frame(width: 288)
    }
}
/// Twee gelijke keuzes, rustig van kleur; alleen het teken heeft de huiskleur.
private struct Opneemtegel: View {
    let naam: String, teken: String, doe: () -> Void
    @State private var erop = false
    init(_ n: String, _ t: String, _ d: @escaping () -> Void) { naam = n; teken = t; doe = d }
    var body: some View {
        Button(action: doe) {
            VStack(spacing: 7) { Image(systemName: teken).font(.system(size: 17, weight: .medium)).foregroundStyle(Huis.accent).frame(height: 20); Text(naam).fontWeight(.medium) }
                .frame(maxWidth: .infinity).frame(height: 66).background(.primary.opacity(erop ? 0.12 : 0.07), in: .rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
        }.buttonStyle(Indruk()).onHover { erop = $0 }.help("Neem op: \(naam.lowercased())").accessibilityLabel("Neem op: \(naam.lowercased())")
    }
    private struct Indruk: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.97 : 1).animation(Veer.vlot, value: c.isPressed) } }
}
private struct Menuregel: View {
    let naam: String, doe: () -> Void
    @State private var erop = false
    init(_ n: String, _ d: @escaping () -> Void) { naam = n; doe = d }
    var body: some View {
        Button(action: doe) { Text(naam).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 26).background(.primary.opacity(erop ? 0.1 : 0), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect) }
            .buttonStyle(.plain).onHover { erop = $0 }
    }
}
