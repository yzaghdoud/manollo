import AVFoundation
import Inleveren
import SwiftUI

struct Koppelen: View {
    @Environment(Voorraad.self) private var v
    @Environment(Verzender.self) private var z
    @Environment(Lezen.self) private var l
    @State private var wis = false
    @Environment(\.dismiss) private var terug
    @State private var opnieuw = false
    @State private var mag: Bool?
    @State private var nieuw: Koppelcode?
    @State private var mis = false
    private var scant: Bool { v.mac == nil || opnieuw }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { terug() } label: { Image(systemName: "chevron.left").foregroundStyle(Huis.stil).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Terug").padding(.leading, -14)
            Text(scant ? "Koppel je Mac" : "Je Mac").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if scant {
                Text(mis ? "Dit is niet de code van Manollo. Kies op je Mac Instellingen, iPhone." : "Open Manollo op je Mac, ga naar Instellingen en kies iPhone. Richt je camera op de code.").foregroundStyle(Huis.stil)
                Group {
                    if mag == true { Lezer { t in gelezen(t) } } else if mag == false {
                        VStack(spacing: 14) { Text("De camera staat uit voor Manollo.").foregroundStyle(Huis.stil); Button("Open Instellingen") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.fontWeight(.medium) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else { Color.clear }
                }.aspectRatio(1, contentMode: .fit).background(Huis.vlak).clipShape(.rect(cornerRadius: 24)).padding(.top, 22)
            } else if let m = v.mac {
                Text(m.geheim == nil ? "Koppel één keer opnieuw. Daarna gaan opnames vanzelf naar je Mac." : "Gekoppeld met \(m.mac). \(bereik)").foregroundStyle(Huis.stil)
                Button("Koppel opnieuw") { opnieuw = true }.buttonStyle(Rustig()).padding(.top, 22)
                if l.stand == .slot || l.stand == .open || l.stand == .opent {
                    Text("Gesprekken op je iPhone").font(.headline).padding(.top, 34).accessibilityAddTraits(.isHeader)
                    Text((l.aantal == 1 ? "1 gesprek" : "\(l.aantal) gesprekken") + ", alleen tekst en versleuteld." + (l.bijgewerkt.map { " Bijgewerkt \(dag($0, los: false)) om \(klok($0))." } ?? "")).foregroundStyle(Huis.stil)
                    Button("Haal ze van deze iPhone") { wis = true }.buttonStyle(Rustig()).padding(.top, 14)
                }
            }
            Spacer()
            Text("Opnames en gesprekken gaan rechtstreeks tussen je iPhone en je Mac. Je wachtwoord komt nooit op je iPhone.").font(.subheadline).foregroundStyle(Huis.stil)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 12).background(Huis.papier).toolbar(.hidden, for: .navigationBar)
        .task(id: scant) {
            #if DEBUG
            if scant { await proef() }
            #endif
            if scant { mag = await AVCaptureDevice.requestAccess(for: .video) }
        }
        .alert("Gesprekken van deze iPhone halen?", isPresented: $wis) { Button("Haal weg", role: .destructive) { l.zetUit(); terug() }; Button("Bewaar", role: .cancel) {} } message: { Text("Op je Mac verandert niets. Opnames die nog niet op je Mac staan, blijven op je iPhone.") }
        .alert("Een andere kluis koppelen?", isPresented: .init(get: { nieuw != nil }, set: { if !$0 { nieuw = nil } }), presenting: nieuw) { n in
            Button("Niet nu", role: .cancel) {}
            Button("Koppel") { koppel(n) }
        } message: { _ in Text("Er staan nog opnames voor je vorige kluis op deze iPhone. Die kun je alleen daar openen.") }
    }
    #if DEBUG
    private func proef() async { if let c = Proef.nieuweCode { try? await Task.sleep(for: .seconds(1)); gelezen(c) } }
    #endif
    private func gelezen(_ t: String) {
        guard nieuw == nil, scant else { return }
        guard let k = Koppelcode(t) else { mis = true; return }
        mis = false
        if v.stukken.contains(where: { $0.sleutel != k.sleutel }) { nieuw = k } else { koppel(k) }
    }
    private func koppel(_ k: Koppelcode) { l.gekoppeld(k.sleutel); v.koppel(k); nieuw = nil; opnieuw = false; z.ga(proef: true) }
    private var bereik: String {
        switch z.stand {
        case .zoekt: "Even kijken of hij bereikbaar is."
        case .geenToestemming: "Zet Lokaal netwerk aan bij Instellingen, Manollo."
        case .nietGevonden: "Hij is nu niet bereikbaar."
        default: z.gezien == nil ? "" : "Opnames gaan vanzelf over."
        }
    }
}

/// De camera, alleen voor QR-codes. Er wordt niets bewaard.
private struct Lezer: UIViewRepresentable {
    let gelezen: (String) -> Void
    final class Beeld: UIView { override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }; var laag: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer } }
    final class Hulp: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let sessie = AVCaptureSession(), rij = DispatchQueue(label: "camera"); var gelezen: (String) -> Void, vorig = ""
        init(_ g: @escaping (String) -> Void) { gelezen = g }
        func metadataOutput(_ o: AVCaptureMetadataOutput, didOutput l: [AVMetadataObject], from c: AVCaptureConnection) { if let t = (l.first as? AVMetadataMachineReadableCodeObject)?.stringValue, t != vorig { vorig = t; gelezen(t) } }
        func begin() {
            rij.async { [self] in
                guard let c = AVCaptureDevice.default(for: .video), let i = try? AVCaptureDeviceInput(device: c), sessie.canAddInput(i) else { return }
                let u = AVCaptureMetadataOutput(); sessie.addInput(i); guard sessie.canAddOutput(u) else { return }
                sessie.addOutput(u); u.setMetadataObjectsDelegate(self, queue: .main); u.metadataObjectTypes = [.qr]; sessie.startRunning()
            }
        }
    }
    func makeCoordinator() -> Hulp { Hulp(gelezen) }
    func makeUIView(context: Context) -> Beeld { let b = Beeld(); b.laag.session = context.coordinator.sessie; b.laag.videoGravity = .resizeAspectFill; context.coordinator.begin(); return b }
    func updateUIView(_ b: Beeld, context: Context) { context.coordinator.gelezen = gelezen }
    static func dismantleUIView(_ b: Beeld, coordinator c: Hulp) { c.rij.async { c.sessie.stopRunning() } }
}
