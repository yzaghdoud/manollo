import SwiftUI
import GesprekkenKit
import LocalAuthentication

/// Het venster dat verschijnt als Claude iets vraagt terwijl de kluis op slot is. Het wachtwoord gaat alleen naar de kluis, nooit naar Claude.
@MainActor final class Ontgrendelbaas {
    /// Zonder titelbalk wil een venster van zichzelf geen toetsen aannemen.
    private final class Venster: NSPanel { override var canBecomeKey: Bool { true } }
    private var p: Venster?
    private unowned let m: Model
    init(_ m: Model) { self.m = m; volg() }
    private func volg() {
        withObservationTracking { _ = m.claudeWacht } onChange: { [weak self] in Task { @MainActor in self?.toon(); self?.volg() } }
    }
    private func toon() {
        guard m.claudeWacht != nil else { p?.orderOut(nil); p = nil; return }
        guard p == nil else { return }
        let n = Venster(contentRect: .init(x: 0, y: 0, width: 384, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        n.level = .floating; n.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; n.isOpaque = false; n.backgroundColor = .clear; n.hasShadow = false
        n.isMovableByWindowBackground = true; n.hidesOnDeactivate = false; n.sharingType = .none; n.becomesKeyOnlyIfNeeded = true; n.isReleasedWhenClosed = false
        #if DEBUG
        n.sharingType = .readOnly // Anders is het venster niet te controleren.
        #endif
        let h = NSHostingController(rootView: Ontgrendelvraag().environment(m).tint(Huis.accent).environment(\.locale, Locale(identifier: "nl_NL"))); h.sizingOptions = .preferredContentSize
        n.contentViewController = h; p = n
        n.layoutIfNeeded()
        if let s = NSScreen.main?.visibleFrame { n.setFrameTopLeftPoint(.init(x: s.midX - n.frame.width / 2, y: s.maxY - s.height * 0.22)) }
        // Bewust niet meteen het toetsenbord pakken: dan zou wat je elders typt in het wachtwoordveld komen.
        n.orderFrontRegardless()
        #if DEBUG
        print("popover: \(n.windowNumber)")
        #endif
    }
}

private struct Ontgrendelvraag: View {
    @Environment(Model.self) private var m
    @State private var geheim = ""
    private func open() { guard !geheim.isEmpty, !m.bezig else { return }; let g = geheim; geheim = ""; Task { await m.ontgrendel(g, herstel: false, stil: true) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text("Ontgrendel voor Claude").font(.headline); Text("Claude wil \(m.claudeWacht ?? "iets opvragen").").foregroundStyle(.primary.opacity(0.7)).fixedSize(horizontal: false, vertical: true) }
            }
            Wachtwoordveld(titel: "Wachtwoord", tekst: $geheim, bezig: m.bezig, mis: m.misgelukt, klaar: open)
            if let f = m.ontgrendelfout { Label(f, systemImage: "exclamationmark.triangle.fill").font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                if m.vingerAan { Button { m.ontgrendelMetVinger(voorClaude: true) } label: { Label("Touch ID", systemImage: "touchid") }.buttonStyle(Paneelknop()).disabled(m.bezig) }
                Spacer()
                Button("Niet nu") { m.nietOntgrendelen() }.buttonStyle(Paneelknop()).keyboardShortcut(.cancelAction)
                Button(m.bezig ? "Openen…" : "Ontgrendel", action: open).buttonStyle(Paneelknop(hoofd: true)).disabled(geheim.isEmpty || m.bezig).opacity(geheim.isEmpty && !m.bezig ? 0.5 : 1)
            }
            Text("Claude ziet je wachtwoord niet.").font(.callout).foregroundStyle(.primary.opacity(0.6))
        }
        .padding(18).frame(width: 360, alignment: .leading).background(Huis.papier.opacity(0.8), in: .rect(cornerRadius: 22)).glassEffect(.regular, in: .rect(cornerRadius: 22)).padding(12)
        .task { if m.vingerAan { m.ontgrendelMetVinger(voorClaude: true) } }
    }
}
