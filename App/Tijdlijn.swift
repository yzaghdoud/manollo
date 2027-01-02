import SwiftUI
import GesprekkenKit

/// Beweging in de app: kort, zonder na te veren. Alleen wat je zelf vastpakt veert een beetje.
enum Veer {
    static let rustig = Animation.spring(duration: 0.35, bounce: 0)
    static let vlot = Animation.spring(duration: 0.22, bounce: 0)
    static let speels = Animation.spring(duration: 0.3, bounce: 0.3)
}

/// Stappen waarmee de tijdlijn in- en uitzoomt.
enum Zoom {
    static func erin(_ z: Double, kleinst: Double) -> Double { min(60, max(z, kleinst) * 1.7) }
    static func uit(_ z: Double, kleinst: Double) -> Double { max(kleinst, max(z, kleinst) / 1.7) }
}

/// Knop in de speler: licht op onder de muis en duikt even weg als je drukt.
struct Tik: ButtonStyle {
    var maat: CGFloat = 32
    func makeBody(configuration c: Configuration) -> some View { Vorm(c: c, maat: maat) }
    private struct Vorm: View {
        @Environment(\.isEnabled) private var aan
        @Environment(\.accessibilityReduceMotion) private var stil
        let c: Configuration, maat: CGFloat
        @State private var erop = false
        var body: some View {
            c.label.frame(minWidth: maat, minHeight: maat).contentShape(.circle)
                .background(.primary.opacity(!aan ? 0 : c.isPressed ? 0.13 : erop ? 0.07 : 0), in: .capsule)
                .scaleEffect(c.isPressed && !stil ? 0.88 : 1).opacity(aan ? 1 : 0.35)
                .animation(c.isPressed ? .easeOut(duration: 0.08) : Veer.speels, value: c.isPressed).animation(.easeOut(duration: 0.15), value: erop)
                .onHover { erop = $0 }
        }
    }
}

/// Kleine zwevende knop van glas, zonder accentkleur.
struct Zweef: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.callout.weight(.medium)).padding(.horizontal, 13).padding(.vertical, 6).contentShape(.capsule).glassEffect(.regular.interactive(), in: .capsule)
            .scaleEffect(c.isPressed ? 0.95 : 1).animation(Veer.vlot, value: c.isPressed)
    }
}

/// Rondje met de beginletters, in de kleur van de spreker. Wie aan het woord is krijgt een ring.
struct Hoofdje: View {
    @Environment(\.colorScheme) private var thema
    let p: Persoon; var maat: CGFloat = 22; var praat = false
    private var letters: String {
        guard p.bekend else { return p.naam.split(separator: " ").last.flatMap { Int($0) }.map(String.init) ?? "?" }
        let d = p.naam.split(separator: " ")
        return ((d.first?.prefix(1) ?? "") + (d.count > 1 ? d.last!.prefix(1) : "")).uppercased()
    }
    var body: some View {
        Text(letters).font(.system(size: maat * 0.42, weight: .medium)).foregroundStyle(.primary).frame(width: maat, height: maat)
            .background(Huis.stem(p.volgorde).opacity(thema == .dark ? 0.38 : 0.2), in: .circle).background(Huis.papier, in: .circle)
            .overlay { Circle().strokeBorder(Huis.stem(p.volgorde), lineWidth: 2).padding(praat ? -3 : 1).opacity(praat ? 1 : 0) }
            .animation(Veer.speels, value: praat).accessibilityHidden(true)
    }
}

/// Zwevende speler met de indeling van Krisp: knoppen, een lijn met schuif, en per spreker een eigen spoor.
struct Spelerbalk: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var s
    @AppStorage("sporen") private var sporen = true
    @AppStorage("tijdlijnzoom") private var zoom = 1.0
    @State private var licht: Int?
    @State private var terug = 0
    @State private var vooruit = 0
    @State private var wie = false
    @State private var balk: CGFloat = 700
    let i: Inhoud, hoogte: CGFloat, beurten: [Inhoud.Beurt]
    init(i: Inhoud, hoogte: CGFloat) { self.i = i; self.hoogte = hoogte; beurten = i.beurten }

    private var nu: Persoon? { s.tijd > 0 ? beurten.last { $0.start <= s.tijd + 0.05 }?.persoon : nil }
    private var open: Bool { sporen && !i.personen.isEmpty }

    var body: some View {
        @Bindable var s = s
        let praat = s.speelt ? nu?.id : nil, volg = i.personen.sorted { $0.tijd > $1.tijd }
        VStack(spacing: 6) {
            if let f = s.fout { Label(f, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary) }
            ZStack {
                HStack(spacing: 2) {
                    if !i.personen.isEmpty {
                        knop(open ? "rectangle.grid.1x2.fill" : "rectangle.grid.1x2", open ? "Verberg de sprekers" : "Toon wie wanneer praat") { withAnimation(Veer.rustig) { sporen.toggle() } }
                        // In een smal venster raakt dit de knoppen in het midden; de namen staan ook onder de titel.
                        if balk >= 390 { knop("person.2", "Sprekers en namen") { wie = true }.popover(isPresented: $wie, arrowEdge: .top) { Sprekersblad(i: i) } }
                    }
                    if open, balk >= 500 {
                        Group {
                            knop("minus.magnifyingglass", "Uitzoomen") { withAnimation(Veer.rustig) { zoom = Zoom.uit(zoom, kleinst: s.kleinsteZoom) } }.disabled(zoom <= s.kleinsteZoom * 1.01)
                            knop("plus.magnifyingglass", "Inzoomen") { withAnimation(Veer.rustig) { zoom = Zoom.erin(zoom, kleinst: s.kleinsteZoom) } }
                        }.transition(.opacity)
                    }
                    Spacer()
                }.foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    knop("gobackward.15", "15 seconden terug", 17) { terug += 1; s.spring(-15) }.symbolEffect(.rotate.counterClockwise, options: .nonRepeating.speed(1.6), value: terug)
                    Button { s.wissel() } label: { Image(systemName: s.speelt ? "pause.fill" : "play.fill").font(.system(size: 23)).contentTransition(.symbolEffect(.replace.downUp)) }
                        .buttonStyle(Tik(maat: 42)).help("Spatiebalk").accessibilityLabel(s.speelt ? "Pauzeer" : "Speel af")
                    knop("goforward.15", "15 seconden vooruit", 17) { vooruit += 1; s.spring(15) }.symbolEffect(.rotate.clockwise, options: .nonRepeating.speed(1.6), value: vooruit)
                    Button { m.springBeurt(1) } label: {
                        Image(systemName: "person").font(.system(size: 16, weight: .medium)).overlay(alignment: .bottomTrailing) { Image(systemName: "arrow.right.circle.fill").font(.system(size: 9, weight: .bold)).background(Huis.papier, in: .circle).offset(x: 5, y: 2) }
                    }.buttonStyle(Tik()).help("Volgende spreker").accessibilityLabel("Volgende spreker")
                    Menu {
                        Picker("Snelheid", selection: $s.snelheid) { ForEach([0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { Text("\(maat($0))×").tag($0) } }.pickerStyle(.inline).labelsHidden()
                    } label: { Text("\(maat(s.snelheid))×").font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText()).frame(minWidth: 40, minHeight: 32) }
                        .menuStyle(.button).buttonStyle(Tik()).menuIndicator(.hidden).fixedSize().help("Snelheid").animation(Veer.vlot, value: s.snelheid)
                }
                let past = balk >= 590 ? 4 : balk >= 500 ? 2 : 0, n = past > 0 && volg.count == past + 1 ? past + 1 : past
                HStack(spacing: 5) {
                    Spacer()
                    ForEach(volg.prefix(n)) { p in
                        Button { volgende(p) } label: { Hoofdje(p: p, maat: 26, praat: p.id == praat) }.buttonStyle(Tik(maat: 30))
                            .onHover { h in withAnimation(Veer.vlot) { licht = h ? p.id : nil } }
                            .help("Naar de volgende keer dat \(p.naam) praat").accessibilityLabel("Volgende beurt van \(p.naam)")
                    }
                    if n > 0, volg.count > n { Button { wie = true } label: { Text("+\(volg.count - n)").font(.callout.weight(.medium)).foregroundStyle(.secondary) }.buttonStyle(Tik(maat: 28)).help("Alle sprekers") }
                }
            }.disabled(!s.klaar).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { balk = $0 }
            Sporen(i: i, beurten: beurten, personen: volg, open: open, praat: praat, rijen: min(8.4, max(3.4, (hoogte - 490) / 29)), zoom: $zoom, licht: $licht)
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, open ? 12 : 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.08), radius: 14, y: 5)
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
    private func volgende(_ p: Persoon) {
        let b = beurten.filter { $0.persoon?.id == p.id }
        if let n = b.first(where: { $0.start > s.tijd + 0.2 }) ?? b.first { s.naar(n.start) }
    }
    private func maat(_ f: Float) -> String { f.formatted(.number.locale(Locale(identifier: "nl_NL"))) }
    private func knop(_ beeld: String, _ naam: String, _ maat: CGFloat = 15, _ doe: @escaping () -> Void) -> some View {
        Button(action: doe) { Image(systemName: beeld).font(.system(size: maat, weight: .medium)).contentTransition(.symbolEffect(.replace)) }.buttonStyle(Tik()).help(naam).accessibilityLabel(naam)
    }
}

/// Bovenaan altijd het hele gesprek op één lijn, zoals in Krisp, met eronder de sprekers.
/// Passen die in beeld, dan loopt de afspeellijn van de schuif door alle sporen. Ingezoomd scrollen de sporen opzij
/// en laat de bovenste lijn zien welk stuk je bekijkt.
private struct Sporen: View {
    @Environment(Model.self) private var m
    @Environment(Speler.self) private var s
    @Environment(\.accessibilityReduceMotion) private var stil
    let i: Inhoud, personen: [Persoon], open: Bool, praat: Int?, rijen: CGFloat
    private let stukken: [Int: [Inhoud.Beurt]]
    private let beurten: [Inhoud.Beurt]
    @Binding var zoom: Double
    @Binding var licht: Int?
    @State private var plek = ScrollPosition(edge: .leading)
    @State private var x: CGFloat = 0
    @State private var y: CGFloat = 0
    @State private var breed: CGFloat = 0
    @State private var volg = true
    @State private var opLijn: CGFloat?
    @State private var opSpoor: CGPoint?
    @State private var sleept = false
    @State private var knijp: Double?
    private static let rij: CGFloat = 29, lijn: CGFloat = 28, kant: CGFloat = 52, tijdas: CGFloat = 13

    init(i: Inhoud, beurten: [Inhoud.Beurt], personen: [Persoon], open: Bool, praat: Int?, rijen: CGFloat, zoom: Binding<Double>, licht: Binding<Int?>) {
        self.i = i; self.beurten = beurten; self.personen = personen; self.open = open; self.praat = praat; self.rijen = rijen; _zoom = zoom; _licht = licht
        stukken = Dictionary(grouping: beurten.filter { $0.persoon != nil }) { $0.persoon!.id }
    }

    private var duur: Double { max(s.duur, 1) }
    private var passend: Double { breed > 0 ? Double(breed) / duur : 0.01 }
    /// Een kort gesprek past er helemaal in. Een lang gesprek krijgt genoeg ruimte om beurten te kunnen zien.
    private var basis: Double { max(passend, 0.25) }
    private var schaal: Double { max(passend, min(40, basis * zoom)) }
    private var scrolt: Bool { schaal > passend * 1.01 }
    private func px(_ t: Double) -> CGFloat { CGFloat(t * schaal) - x }
    private var dik: Bool { sleept || opLijn != nil }

    var body: some View {
        let hoog = CGFloat(personen.count) * Self.rij, zicht = min(CGFloat(personen.count), rijen) * Self.rij, kop = scrolt ? Self.tijdas : 0, totaal = max(1, personen.map(\.tijd).reduce(0, +))
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Text(Tijd.kort(s.tijd)).font(.callout.monospacedDigit()).frame(width: Self.kant, height: Self.lijn, alignment: .trailing)
                if open {
                    VStack(spacing: 0) { ForEach(personen) { p in SprekerKnop(p: p, i: i) { Hoofdje(p: p, praat: p.id == praat) }.frame(width: Self.kant, height: Self.rij, alignment: .trailing).opacity(dof(p) ? 0.35 : 1) } }
                        .offset(y: -y).frame(height: zicht, alignment: .top).padding(.horizontal, 4).clipped().padding(.horizontal, -4).padding(.top, kop)
                }
            }
            VStack(spacing: 0) {
                hoofdlijn.zIndex(1)
                if open { sporen(hoog, zicht, totaal).padding(.top, kop).transition(.opacity) }
            }
            .overlay(alignment: .topLeading) {
                Afspeelpunt(px: { CGFloat($0 * passend) }, breed: breed, knop: true, hoog: open && !scrolt ? Self.lijn + zicht : 0, dik: dik, sleept: sleept).allowsHitTesting(false)
            }
            Text(Tijd.kort(s.duur)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: Self.kant, height: Self.lijn, alignment: .leading)
        }
        .disabled(!s.klaar).opacity(s.klaar ? 1 : 0.5)
        .onChange(of: s.tijd) { oud, nu in
            // Springen brengt het punt altijd in beeld; bij afspelen schuift het spoor mee zolang je zelf niet weg bent gescrold.
            if abs(nu - oud) > 1.5 { volg = true }
            if volg, !inBeeld(nu) { breng(nu) }
        }
        .onChange(of: zoom) { oud, _ in
            // Zoomen rond de plek waar je luistert, of anders het midden.
            let was = max(passend, min(40, basis * oud)), p = CGFloat(s.tijd * was) - x, t = p >= 0 && p <= breed ? s.tijd : Double(x + breed / 2) / was, l = CGFloat(t * was) - x
            Task { schuif(x: CGFloat(t * schaal) - l) }
        }
        .onChange(of: praat) { _, id in
            // Wie praat hoort in beeld, ook bij een grote groep.
            guard volg, let n = personen.firstIndex(where: { $0.id == id }) else { return }
            let b = CGFloat(n) * Self.rij
            if b < y { withAnimation(stil ? nil : Veer.rustig) { schuif(y: b) } } else if b + Self.rij > y + zicht { withAnimation(stil ? nil : Veer.rustig) { schuif(y: b + Self.rij - zicht) } }
        }
        .onChange(of: passend / basis, initial: true) { _, k in s.kleinsteZoom = k }
        .onChange(of: s.duur) { if s.tijd > 0 { breng(s.tijd) } }
        #if DEBUG
        .task { if let w = Proef.argument("-wijs")?.split(separator: ",").compactMap({ Double($0) }), w.count == 2 { try? await Task.sleep(for: .seconds(4)); opSpoor = .init(x: x + w[0], y: w[1]) } }
        #endif
        .accessibilityElement(children: .contain).accessibilityLabel("Positie").accessibilityValue(Tijd.kort(s.tijd))
        .accessibilityAdjustableAction { s.spring($0 == .increment ? 15 : -15) }
    }

    private func dof(_ p: Persoon) -> Bool { licht != nil && licht != p.id }

    /// Het hele gesprek. Klik of sleep om te spoelen.
    private var hoofdlijn: some View {
        let h: CGFloat = dik ? 7 : 5
        return ZStack(alignment: .leading) {
            Capsule().fill(.primary.opacity(0.13)).frame(height: h)
            if open, scrolt { Capsule().fill(.primary.opacity(0.26)).frame(width: max(h, breed * CGFloat(passend / schaal)), height: h).offset(x: x * CGFloat(passend / schaal)).transition(.opacity) }
        }
        .frame(maxWidth: .infinity).frame(height: Self.lijn).contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { breed = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { d in if !sleept { withAnimation(Veer.speels) { sleept = true } }; volg = true; opLijn = d.location.x; s.naar(Double(min(breed, max(0, d.location.x))) / passend) }
            .onEnded { d in withAnimation(Veer.speels) { sleept = false }; if d.location.y < 0 || d.location.y > Self.lijn { opLijn = nil } })
        .onContinuousHover { f in
            if case .active(let q) = f, s.klaar { if opLijn == nil { withAnimation(Veer.vlot) { opLijn = q.x } } else { opLijn = q.x } } else if !sleept { withAnimation(Veer.vlot) { opLijn = nil } }
        }
        .overlay(alignment: .topLeading) { if let l = opLijn { Wijzer(i: i, beurten: beurten, t: Double(min(breed, max(0, l))) / passend, l: l, breed: breed, y: 2) } }
    }

    private func sporen(_ hoog: CGFloat, _ zicht: CGFloat, _ totaal: Double) -> some View {
        ScrollView([.horizontal, .vertical]) {
            Color.clear.frame(width: max(1, CGFloat(duur * schaal)), height: hoog).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in opSpoor = d.location; s.naar(Double(d.location.x) / schaal) })
                .onContinuousHover { f in
                    if case .active(let q) = f, s.klaar { if opSpoor == nil { withAnimation(Veer.vlot) { opSpoor = q } } else { opSpoor = q } } else { withAnimation(Veer.vlot) { opSpoor = nil } }
                }
        }
        .scrollPosition($plek).scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.x, $0.contentOffset.y] } action: { _, g in x = max(0, g[0]); y = max(0, g[1]) }
        .onScrollPhaseChange { _, f in if f == .interacting { volg = false } }
        .simultaneousGesture(MagnifyGesture().onChanged { let b = knijp ?? max(zoom, s.kleinsteZoom); knijp = b; zoom = min(60, max(s.kleinsteZoom, b * $0.magnification)) }.onEnded { _ in knijp = nil })
        .background(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(personen) { p in
                    Spoor(stukken: stukken[p.id] ?? [], kleur: Huis.stem(p.volgorde), duur: duur, aan: aangewezen(p), schaal: schaal, x: x).frame(height: Self.rij).opacity(dof(p) ? 0.25 : 1)
                }
            }.offset(y: -y).frame(height: zicht, alignment: .top).clipped().allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) { namen(totaal).offset(y: -y).frame(height: zicht, alignment: .top).clipped() }
        .overlay(alignment: .topLeading) { if scrolt { tijden.offset(y: -Self.tijdas).allowsHitTesting(false).transition(.opacity) } }
        .overlay(alignment: .topLeading) {
            if scrolt { Afspeelpunt(px: { px($0) }, breed: breed, knop: false, hoog: zicht, dik: false, sleept: sleept).allowsHitTesting(false).transition(.opacity) }
        }
        .overlay(alignment: .topLeading) { if let q = opSpoor { Wijzer(i: i, beurten: beurten, t: Double(q.x) / schaal, l: q.x - x, breed: breed, y: q.y - y - 10) } }
        .overlay(alignment: .topTrailing) {
            if !volg, s.speelt, !inBeeld(s.tijd) { Button("Naar nu") { volg = true; breng(s.tijd) }.buttonStyle(Zweef()).transition(.scale(scale: 0.9).combined(with: .opacity)) }
        }
        .frame(height: zicht)
    }

    /// De beurt onder de muis, in het spoor van die persoon.
    private func aangewezen(_ p: Persoon) -> Double? {
        guard let q = opSpoor, let n = personen.firstIndex(where: { $0.id == p.id }), Int(q.y / Self.rij) == n else { return nil }
        return Double(q.x) / schaal
    }

    private var tijden: some View {
        Canvas { c, maat in
            let stap = [5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600].first { Double($0) * schaal >= 90 } ?? 7200
            var t = Double(Int(Double(x) / schaal) / stap * stap)
            while t <= duur, px(t) < maat.width { c.draw(Text(Tijd.kort(t)).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary), at: CGPoint(x: px(t), y: 5), anchor: t == 0 ? .leading : .center); t += Double(stap) }
        }.frame(height: Self.tijdas)
    }

    private func namen(_ totaal: Double) -> some View {
        VStack(spacing: 0) {
            ForEach(personen) { p in
                HStack(spacing: 6) {
                    SprekerKnop(p: p, i: i, proef: true) { Text(m.voorstel(p).map { "\($0.naam)?" } ?? p.naam).fontWeight(p.id == praat ? .semibold : .regular).foregroundStyle(p.bekend ? .primary : .secondary).lineLimit(1).contentShape(.rect) }
                    Spacer(minLength: 8).allowsHitTesting(false)
                    Text((p.tijd / totaal).formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "nl_NL")))).foregroundStyle(.secondary).monospacedDigit().allowsHitTesting(false)
                }.font(.callout).frame(height: 17).padding(.bottom, Self.rij - 17).opacity(dof(p) ? 0.35 : 1)
            }
        }
    }

    private func inBeeld(_ t: Double) -> Bool { let l = px(t); return l >= -1 && l <= breed * (scrolt ? 0.94 : 1.01) }
    private func breng(_ t: Double) { withAnimation(stil || sleept ? nil : Veer.rustig) { schuif(x: CGFloat(t * schaal) - breed * (sleept ? 0.5 : 0.15)) } }
    private func schuif(x a: CGFloat? = nil, y b: CGFloat? = nil) { plek.scrollTo(point: .init(x: min(max(0, CGFloat(duur * schaal) - breed), max(0, a ?? x)), y: max(0, b ?? y))) }
}

/// Wat je hoort op de plek onder de muis: wie, wanneer en de eerste woorden.
private struct Wijzer: View {
    @Environment(\.accessibilityReduceMotion) private var stil
    let i: Inhoud, beurten: [Inhoud.Beurt], t: Double, l: CGFloat, breed: CGFloat, y: CGFloat
    private static let maat: CGFloat = 270
    private func laatste<T>(_ a: [T], _ start: (T) -> Double) -> T? {
        var l = 0, h = a.count
        while l < h { let c = (l + h) / 2; if start(a[c]) <= t { l = c + 1 } else { h = c } }
        return l > 0 ? a[l - 1] : nil
    }
    var body: some View {
        let p = laatste(beurten, \.start)?.persoon, a = laatste(i.alineas, \.start)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let p { Circle().fill(Huis.stem(p.volgorde)).frame(width: 7, height: 7); Text(p.naam).fontWeight(.medium).lineLimit(1) }
                Text(Tijd.kort(t)).monospacedDigit().foregroundStyle(.secondary)
            }
            if let a { Text(a.tekst).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading) }
        }
        .font(.callout).padding(.horizontal, 12).padding(.vertical, 8)
        .background(Huis.papier, in: .rect(cornerRadius: 11)).overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.1)) }
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .frame(width: Self.maat, height: 90, alignment: l < Self.maat / 2 ? .bottomLeading : l > breed - Self.maat / 2 ? .bottomTrailing : .bottom)
        .offset(x: min(max(0, l - Self.maat / 2), max(0, breed - Self.maat)), y: y - 90)
        .allowsHitTesting(false).transition(stil ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
    }
}

/// Eén spreker: een dunne grijze lijn met daarop wanneer die praat. Beurten die bijna aan elkaar zitten worden één streep, korte een rustige stip.
private struct Spoor: View, Animatable {
    let stukken: [Inhoud.Beurt], kleur: Color, duur: Double, aan: Double?
    var schaal: Double, x: CGFloat
    var animatableData: Double { get { schaal } set { schaal = newValue } }
    var body: some View {
        Canvas { c, maat in
            let px = { (t: Double) in CGFloat(t * schaal) - x }, y = maat.height - 9 + 2.5
            func streep(_ l: CGFloat, _ r: CGFloat, _ h: CGFloat, _ k: Color) { c.fill(Path(roundedRect: CGRect(x: l, y: y - h / 2, width: r - l, height: h), cornerRadius: h / 2), with: .color(k)) }
            streep(max(-4, px(0)), min(maat.width + 4, px(duur)), 5, .primary.opacity(0.09))
            var l: CGFloat = 0, r: CGFloat = -1, vol = false
            func klaar() { if r > l, r >= 0, l <= maat.width { streep(vol ? l - 1.5 : l, vol ? r + 1.5 : r, vol ? 8 : 5, kleur) } }
            for b in stukken {
                let e = min(b.eind, duur), a = px(b.start), z = max(a + 5, px(e) - 1), raak = aan.map { $0 >= b.start && $0 < e } ?? false
                if r > l, a - r < 2 { r = max(r, z); vol = vol || raak } else { klaar(); l = a; r = z; vol = raak }
                if a > maat.width { break }
            }
            klaar()
        }
    }
}

/// De schuif, met of zonder de lijn door de sporen. Loopt vloeiend mee met het geluid en glijdt naar een nieuwe plek.
private struct Afspeelpunt: View {
    @Environment(Speler.self) private var s
    @Environment(\.accessibilityReduceMotion) private var stil
    let px: (Double) -> CGFloat, breed: CGFloat, knop: Bool, hoog: CGFloat, dik: Bool, sleept: Bool
    @State private var rust = true
    @State private var loper = Loper()
    /// Loopt elk beeld een stukje naar de echte tijd toe.
    private final class Loper {
        var t: Double?, op = Date()
        func naar(_ doel: Double, _ nu: Date, direct: Bool) -> Double {
            let dt = min(0.1, max(0, nu.timeIntervalSince(op))); op = nu
            guard let w = t, !direct, abs(doel - w) > 0.002 else { t = doel; return doel }
            let n = w + (doel - w) * (1 - exp(-dt * 20)); t = n; return n
        }
    }
    var body: some View {
        TimelineView(.animation(paused: rust && !s.speelt)) { c in
            let l = px(loper.naar(s.exact, c.date, direct: stil || sleept)), zien = l >= -1 && l <= breed + 1
            ZStack(alignment: .top) {
                Capsule().fill(.primary.opacity(0.8)).frame(width: 1.5, height: max(0, knop ? hoog - 14 : hoog)).offset(y: knop ? 14 : 0)
                if knop {
                    RoundedRectangle(cornerRadius: 5).fill(Color(light: 0xF2F2F4, dark: 0xE8E8EA)).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color(light: 0x3A3A3C, dark: 0x000000).opacity(0.85), lineWidth: 1.3) }
                        .frame(width: 11, height: 17).shadow(color: .black.opacity(0.18), radius: dik ? 4 : 1.5, y: 1).scaleEffect(dik ? 1.22 : 1).offset(y: 5.5)
                        .animation(Veer.speels, value: dik)
                }
            }.frame(width: 14).offset(x: l - 7).opacity(zien ? 1 : 0)
        }
        .task(id: s.tijd) { guard !s.speelt else { return }; rust = false; try? await Task.sleep(for: .milliseconds(450)); if !Task.isCancelled { rust = true } }
    }
}
