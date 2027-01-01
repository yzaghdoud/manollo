import SwiftUI
import GesprekkenKit

/// Het venstertje onder in beeld zolang je dicteert. Het pakt nooit het toetsenbord af, anders raakt de cursor zijn plek kwijt.
@MainActor final class Dicteerbaas {
    private var p: NSPanel?
    private unowned let d: Dicteerder
    private var weg: Task<Void, Never>?
    static let maat = NSSize(width: 460, height: 300)
    init(_ d: Dicteerder) { self.d = d; volg() }
    private func volg() { withObservationTracking { _ = d.staat } onChange: { [weak self] in Task { @MainActor in self?.toon(); self?.volg() } } }
    private func toon() {
        weg?.cancel()
        // Even wachten, zodat het venstertje kan wegzakken.
        if d.staat == .rust { weg = Task { [weak self] in try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { self?.p?.orderOut(nil) } }; return }
        if p == nil {
            let n = NSPanel(contentRect: .init(origin: .zero, size: Self.maat), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            n.level = .statusBar; n.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]; n.isOpaque = false; n.backgroundColor = .clear; n.hasShadow = false
            n.hidesOnDeactivate = false; n.becomesKeyOnlyIfNeeded = true; n.isReleasedWhenClosed = false
            // Deel je je scherm, dan ziet niemand wat je net dicteerde.
            n.sharingType = .none
            #if DEBUG
            if !ProcessInfo.processInfo.arguments.contains("-geheim") { n.sharingType = .readOnly }
            #endif
            n.contentViewController = NSHostingController(rootView: Dicteervenster().environment(d).tint(Huis.accent).environment(\.locale, Locale(identifier: "nl_NL")))
            n.setContentSize(Self.maat); p = n
        }
        if let p, !p.isVisible, let s = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.visibleFrame { p.setFrameOrigin(.init(x: s.midX - Self.maat.width / 2, y: s.minY + 6)) }
        p?.orderFrontRegardless()
        #if DEBUG
        if let p { print("dicteervenster:", p.windowNumber) }
        #endif
    }
}

private struct Dicteervenster: View {
    @Environment(Dicteerder.self) private var d
    @Environment(\.accessibilityReduceMotion) private var stil
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Group {
                switch d.staat {
                case .rust: EmptyView()
                case .luistert(let vast): Luister(vast: vast)
                case .verwerkt: pil { ProgressView().controlSize(.small); Text("Uitschrijven") }
                case .geplaatst: pil { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Huis.accent); Text("Staat erin") }
                case .melding(let t): Text(t).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: 380).glassEffect(.regular, in: .rect(cornerRadius: 20))
                case .klaar(let r): Klaar(reden: r)
                }
            }
            .background(Huis.papier.opacity(d.staat == .rust ? 0 : 0.55), in: .rect(cornerRadius: 22))
            .transition(stil ? .opacity : .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
        }
        .padding(12).frame(width: Dicteerbaas.maat.width, height: Dicteerbaas.maat.height)
        .animation(stil ? .easeOut(duration: 0.15) : Veer.vlot, value: d.staat)
    }
    private func pil(@ViewBuilder _ i: () -> some View) -> some View { HStack(spacing: 9) { i() }.fontWeight(.medium).padding(.horizontal, 18).frame(height: 44).glassEffect(.regular, in: .capsule) }
}

/// De balkjes zijn je eigen stem: blijven ze plat, dan hoort de app je niet.
private struct Luister: View {
    @Environment(Dicteerder.self) private var d
    let vast: Bool
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                if vast { Button { d.breekAf() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 6) }.buttonStyle(Paneelknop()).help("Gooi weg").accessibilityLabel("Gooi dit dictaat weg") }
                HStack(spacing: 2.5) {
                    ForEach(d.luid.indices, id: \.self) { i in
                        Capsule().fill(d.luid[i] > 0.12 ? AnyShapeStyle(Huis.accent) : AnyShapeStyle(.primary.opacity(0.28))).frame(width: 3, height: 4 + 22 * d.luid[i])
                    }
                }.frame(height: 28).animation(.linear(duration: 0.05), value: d.luid).accessibilityElement(children: .ignore).accessibilityLabel(d.hoort ? "Luistert, je stem komt binnen" : "Luistert, maar hoort niets")
                Text(Tijd.kort(d.duur)).monospacedDigit().foregroundStyle(.primary.opacity(0.7)).fixedSize()
                if vast { Button { d.stop() } label: { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).frame(width: 8) }.buttonStyle(Paneelknop(hoofd: true)).help("Klaar").accessibilityLabel("Klaar, zet de tekst neer") }
                else { Button { d.zetVast() } label: { Image(systemName: "lock.open.fill").font(.system(size: 11)).frame(width: 8) }.buttonStyle(Paneelknop()).help("Zet vast").accessibilityLabel("Zet vast, zodat je de toets kunt loslaten") }
            }
            if !d.hoort { Text(d.micNaam.isEmpty ? "Ik hoor niets." : "Ik hoor niets via \(d.micNaam).").font(.callout).lineLimit(1) }
        }
        .padding(.horizontal, 14).padding(.vertical, 8).glassEffect(.regular, in: .rect(cornerRadius: 22)).animation(Veer.vlot, value: d.hoort)
    }
}

private struct Klaar: View {
    @Environment(Dicteerder.self) private var d
    let reden: Plaatser.Reden?
    @State private var geopend = false
    @State private var mag = false
    private var app: String { d.doel?.naam ?? "deze app" }
    private var uitleg: String {
        switch reden {
        case nil: "Getypt. Staat het er niet? Kopieer het dan."
        case .geenToestemming where mag: "Het mag nu in \(app). Dicteer opnieuw, of kopieer deze tekst."
        case .geenToestemming where geopend && Plaatser.perApp: "Klik in de lijst op +, kies Manollo en dan Kies apps. Kies \(app) en zet het op Altijd."
        case .geenToestemming where geopend: "Zet Manollo aan in de lijst Toegankelijkheid."
        case .geenToestemming: "Ik mag nog geen tekst in \(app) zetten."
        case .wachtwoordveld: "Je cursor staat in een wachtwoordveld. Daar typ ik niets."
        case .andereApp: "Je wisselde van app, dus ik heb niets getypt."
        case .nietGelukt: "Hier kon ik de tekst niet neerzetten."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(uitleg).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            if let t = d.laatste, reden != nil { Text(t).lineLimit(5).foregroundStyle(.primary.opacity(0.72)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
            HStack(spacing: 8) {
                Button("Kopieer") { d.kopieer() }.buttonStyle(Paneelknop(hoofd: true))
                if reden == .geenToestemming, !mag { Button("Sta toe…") { geopend = true; Plaatser.vraagToestemming() }.buttonStyle(Paneelknop()) }
                Spacer(); Button("Sluit") { d.sluit() }.buttonStyle(Paneelknop())
            }
        }
        .task { while reden == .geenToestemming, !mag, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); if let b = d.doel?.id { mag = Plaatser.mag(in: b) } } }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-geopend") { geopend = true } }
        #endif
        .padding(14).frame(width: 372, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}
