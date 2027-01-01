import SwiftUI
import GesprekkenKit

/// Het invulveld voor een wachtwoord of herstelcode, overal hetzelfde. Met `open` zit de knop in het veld zelf.
struct Wachtwoordveld: View {
    let titel: String
    @Binding var tekst: String
    var code = false, direct = false, bezig = false
    /// Gaat omhoog als het niet klopte. Het veld schudt dan kort en staat klaar voor een nieuwe poging.
    var mis = 0
    var open: (() -> Void)?
    var klaar: () -> Void = {}
    @State private var zichtbaar = false
    @State private var boven = false
    @FocusState private var focus: Bool
    @Environment(\.accessibilityReduceMotion) private var rustig
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.controlActiveState) private var venster
    private var groot: Bool { open != nil }
    /// Alleen oplichten als wat je typt hier ook echt terechtkomt.
    private var actief: Bool { focus && venster == .key }
    private func verstuur() { zichtbaar = false; if let open { open() } else { klaar() } }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if code { TextField(titel, text: $tekst).font(.body.monospaced()).autocorrectionDisabled() }
                else if zichtbaar { TextField(titel, text: $tekst).autocorrectionDisabled() }
                else { SecureField(titel, text: $tekst) }
            }.textFieldStyle(.plain).font(groot ? .title3 : .body).offset(y: groot ? 1 : 0).focused($focus).onSubmit(verstuur).frame(maxWidth: .infinity)
            if !code, !tekst.isEmpty {
                Button { zichtbaar.toggle(); Task { focus = true } } label: { Image(systemName: zichtbaar ? "eye.slash" : "eye").foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(.rect) }
                    .buttonStyle(.plain).help(zichtbaar ? "Verberg wachtwoord" : "Toon wachtwoord").accessibilityLabel(zichtbaar ? "Verberg wachtwoord" : "Toon wachtwoord")
            }
            if groot {
                Button(action: verstuur) {
                    ZStack {
                        if bezig { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.right").font(.body.weight(.semibold)).foregroundStyle(tekst.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color(light: 0xFFFFFF, dark: 0x1A0D08))) }
                    }.frame(width: 34, height: 34).background(tekst.isEmpty || bezig ? AnyShapeStyle(Color.primary.opacity(0.07)) : AnyShapeStyle(Huis.accent), in: .circle).contentShape(.circle)
                }.buttonStyle(Indruk()).disabled(tekst.isEmpty || bezig).help("Open").accessibilityLabel("Open").animation(Veer.vlot, value: tekst.isEmpty)
            }
        }
        .padding(.leading, groot ? 20 : 14).padding(.trailing, groot ? 6 : 8).frame(height: groot ? 46 : 36)
        .background { Capsule().fill(Color(light: 0xFFFFFF, dark: 0x2A2A2C)); Capsule().fill(Color.primary.opacity(actief ? 0 : boven ? 0.06 : 0.035)) }
        .overlay { Capsule().strokeBorder(actief ? AnyShapeStyle(Huis.accent.opacity(0.75)) : AnyShapeStyle(Color.primary.opacity(contrast == .increased ? 0.5 : 0.14)), lineWidth: actief ? 1.5 : 1) }
        .background { Capsule().inset(by: -2).stroke(Huis.accent.opacity(actief ? 0.18 : 0), lineWidth: 4) }
        .animation(Veer.vlot, value: actief)
        .contentShape(.capsule).onTapGesture { focus = true }.onHover { boven = $0 }
        .keyframeAnimator(initialValue: 0.0, trigger: mis) { v, x in v.offset(x: rustig ? 0 : x) } keyframes: { _ in
            KeyframeTrack { for x in [-9.0, 8, -6, 4, -2, 0] { CubicKeyframe(x, duration: 0.065) } }
        }
        .onChange(of: mis) { focus = true }.onChange(of: code) { focus = true }
        .onAppear { if direct { focus = true } }
    }
    private struct Indruk: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.92 : 1).animation(Veer.vlot, value: c.isPressed) } }
}

/// Een stem die stilvalt waar het wachtwoord komt. Alleen versiering, dus stilstaand en onzichtbaar voor VoiceOver.
struct Stilte: View {
    var body: some View {
        Canvas { c, maat in
            let stap = 9.0, n = Int(maat.width / stap / 2), midden = maat.width / 2
            for i in 0..<n {
                let x = Double(i) * stap + stap / 2, ver = max(0, min(1, (x - 80) / 560))
                let golf = abs(sin(Double(i) * 0.61) * 0.6 + sin(Double(i) * 0.23 + 1.1) * 0.5 + sin(Double(i) * 1.7) * 0.25)
                let h = max(3, 3 + golf * ver * ver * 120), o = x < 80 ? 0 : 0.06 + 0.11 * ver
                for s in [-1.0, 1] { c.fill(Path(roundedRect: .init(x: midden + s * x - 1.5, y: (maat.height - h) / 2, width: 3, height: h), cornerRadius: 1.5), with: .color(.primary.opacity(o))) }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
