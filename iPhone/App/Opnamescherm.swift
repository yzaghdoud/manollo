import SwiftUI

/// Wit en leeg. Na tien seconden zwart, met alleen de tijd.
struct Opnamescherm: View {
    @Environment(Opnemer.self) private var o
    @Environment(\.accessibilityVoiceOverEnabled) private var voorlezen
    @Environment(\.accessibilityReduceMotion) private var kalm
    @FocusState private var typt: Bool
    @State private var laatst = Date.now
    @State private var donker = false
    private var titel: Binding<String> { .init(get: { o.stuk?.titel ?? "" }, set: { o.noem($0); laatst = .now }) }
    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Naam van het gesprek", text: titel).accessibilityLabel("Naam van het gesprek").font(.title2.weight(.semibold)).focused($typt).submitLabel(.done).frame(minHeight: 44)
                HStack(spacing: 12) {
                    Text(Tijd.kort(o.duur)).monospacedDigit().contentTransition(.identity)
                    if o.pauze == nil { Meter(luid: o.luid) }
                    Text(stand).lineLimit(1).minimumScaleFactor(0.8)
                }.foregroundStyle(Huis.stil).accessibilityElement(children: .combine)
                if let p = o.pauze, p != .zelf { Text("Alles tot \(o.tot.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())) is bewaard.").padding(.top, 16) }
                Spacer()
                HStack(spacing: 12) {
                    Spacer()
                    if o.pauze == nil { Button("Pauze") { o.zetPauze() } } else { Button("Ga verder") { o.verder() } }
                    Button("Stop") { typt = false; o.stop() }
                    Spacer()
                }.buttonStyle(Rustig(breed: 122)).padding(.bottom, 12)
            }.padding(.horizontal, 24).padding(.top, 8).background(Huis.papier).contentShape(.rect).onTapGesture { typt = false; laatst = .now }.accessibilityHidden(donker)
            if donker {
                Button { laatst = .now; donker = false } label: {
                    Color.black.overlay(alignment: .bottom) { Text(Tijd.kort(o.duur)).font(.subheadline).monospacedDigit().foregroundStyle(Color(white: 0.47)).padding(.bottom, 54) }
                }.buttonStyle(.plain).ignoresSafeArea().accessibilityLabel("Toon de knoppen").transition(.opacity)
            }
        }
        .statusBarHidden(donker).persistentSystemOverlays(donker ? .hidden : .automatic)
        .animation(kalm ? nil : .easeInOut(duration: donker ? 0.6 : 0.15), value: donker)
        .onChange(of: o.pauze) { laatst = .now; donker = false }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if typt { laatst = .now }
                if !donker, o.pauze == nil, !voorlezen, -laatst.timeIntervalSinceNow >= 10 { donker = true }
            }
        }
    }
    private var stand: String {
        switch o.pauze { case .zelf: "Gepauzeerd"; case .telefoontje: "Gepauzeerd door een telefoontje"; case .anders: "Gepauzeerd"; case nil: o.let_op ?? "" }
    }
}

/// Een dun streepje dat meegaat met het geluid: genoeg om te zien dat de microfoon werkt.
private struct Meter: View {
    let luid: Double
    var body: some View {
        Huis.lijn.frame(width: 48, height: 2).overlay(alignment: .leading) { Huis.stil.frame(width: max(2, 48 * luid), height: 2) }.clipShape(.capsule).animation(.linear(duration: 0.25), value: luid).accessibilityHidden(true)
    }
}
