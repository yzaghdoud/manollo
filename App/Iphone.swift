import AppKit
import CoreImage.CIFilterBuiltins
import GesprekkenKit
import SwiftUI
import Teruglezen
import UniformTypeIdentifiers

/// Opnames van de iPhone: koppelen, en binnenhalen met AirDrop. Vanzelf ontvangen staat in `Iphonelijn`.
struct Ontvangen: Equatable { let kop: String, tekst: String }

extension Model {
    /// Legt opnames in het postvak. Kan ook als Manollo op slot is; lezen kan pas na het ontgrendelen.
    func ontvang(_ u: [URL]) {
        NSApp.activate()
        guard let plek, plek.bestaat else { fout = "Maak eerst een kluis of sluit de schijf aan waar je gesprekken op staan. Open de opname daarna opnieuw."; return }
        Task {
            var goed: [URL] = [], mis: String?
            for x in u {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        let mag = x.startAccessingSecurityScopedResource(); defer { if mag { x.stopAccessingSecurityScopedResource() } }
                        try Ontvangst.neemAan(x, plek: plek)
                    }.value
                    goed.append(x)
                } catch { mis = error.localizedDescription }
            }
            if let mis { fout = goed.isEmpty ? mis : mis + (goed.count == 1 ? " De andere opname staat wel op je Mac." : " De andere \(goed.count) opnames staan wel op je Mac.") }
            guard !goed.isEmpty else { return }
            haalIphoneBinnen()
            // Het bestand in Downloads is nu dubbel. Lukt opruimen niet, dan zegt Manollo waar het staat.
            let weg = goed.filter { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }.count
            guard mis == nil else { return }
            let een = goed.count == 1
            ontvangen = .init(kop: een ? "De opname staat op je Mac" : "\(goed.count) opnames staan op je Mac",
                tekst: (isOpen ? "Het transcript wordt nu gemaakt." : "Ontgrendel Manollo, dan wordt het transcript gemaakt.") + (een ? " Je kunt hem op je iPhone wissen." : " Je kunt ze op je iPhone wissen.")
                    + (weg == goed.count ? "" : een ? " Het bestand in je map Downloads mag weg." : " De bestanden in je map Downloads mogen weg."))
        }
    }
    // MARK: Lezen op de iPhone

    /// Zet veranderde gesprekken klaar voor de iPhone, even nadat het rustig is.
    func werkIphoneBij(meteen: Bool = false) {
        guard let archief, let bak = iphone.lezen, iphone.lezer != nil else { return }
        leeswerk?.cancel()
        leeswerk = Task { [weak self] in
            if !meteen { try? await Task.sleep(for: .seconds(4)) }; guard !Task.isCancelled else { return }
            let w = Task.detached(priority: .utility) { try bak.werkBij(archief) { Task.isCancelled } }
            _ = await withTaskCancellationHandler { try? await w.value } onCancel: { w.cancel() }; self?.iphone.kijkLezer()
        }
    }
    /// Een iPhone wil je gesprekken lezen. Alleen jij kunt dat goedkeuren, met de kluis open.
    func vraagLezer() {
        guard isOpen, leesvenster == nil, let v = iphone.verzoek, let plek, let kluis = try? KluisMeta.openbaar(plek) else { return }
        let a = NSAlert(); leesvenster = a
        Task {
            let code = await Task.detached { Leescode.cijfers(v.openbaar, kluis: kluis) }.value
            a.messageText = "Mag \(v.naam) je gesprekken lezen?"
            a.informativeText = "Staat op je iPhone dezelfde code?\n\n\(code)\n\nDan komt de tekst van al je gesprekken versleuteld op je iPhone, achter Face ID. Het geluid blijft op je Mac."
            a.addButton(withTitle: "Code klopt, sta toe"); a.addButton(withTitle: "Weiger"); a.addButton(withTitle: "Later")
            // Return geeft niet per ongeluk toestemming; Esc is later.
            a.buttons[0].keyEquivalent = ""; a.buttons[2].keyEquivalent = "\u{1b}"
            guard let w = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { leesvenster = nil; return }
            let r = await a.beginSheetModal(for: w); leesvenster = nil
            if r == .alertFirstButtonReturn { keurLezerGoed(v) } else if r == .alertSecondButtonReturn { iphone.lezen?.weiger(); iphone.kijkLezer() }
        }
    }
    func keurLezerGoed(_ v: Leesbak.Verzoek) {
        guard let archief, let bak = iphone.lezen else { return }
        Task {
            do { try await Task.detached(priority: .userInitiated) { try bak.keurGoed(v, archief) }.value } catch { fout = error.localizedDescription }
            iphone.kijkLezer(); vraagLezer()
        }
    }
    func stopLezen() {
        guard let archief, let bak = iphone.lezen else { return }
        leeswerk?.cancel(); Task { do { try await Task.detached { try bak.zetUit(archief) }.value } catch { fout = error.localizedDescription }; iphone.kijkLezer() }
    }
    func kiesOpname() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.prompt = "Voeg toe"; p.message = "Kies de opname die je met AirDrop kreeg. Die staat in Downloads."
        p.allowedContentTypes = [UTType(exportedAs: "app.manollo.opname")]
        if p.runModal() == .OK, !p.urls.isEmpty { ontvang(p.urls) }
    }
}

struct Iphoneinstelling: View {
    @Environment(Model.self) private var m
    #if DEBUG
    static var proeftoon = false
    @State private var toon = Self.proeftoon
    #else
    @State private var toon = false
    #endif
    @State private var weg = false
    @State private var stop = false
    /// De naam die je op je iPhone terugziet.
    private static let mac = Host.current().localizedName ?? "je Mac"
    private var kluis: Data? { m.plek.flatMap { $0.bestaat ? try? KluisMeta.openbaar($0) : nil } }
    private var code: NSImage? {
        guard let s = kluis, let g = m.iphone.geheim else { return nil }
        let f = CIFilter.qrCodeGenerator(); f.message = Data(Koppelcode(sleutel: s, mac: Self.mac, geheim: g).tekst.utf8); f.correctionLevel = "M"
        guard let b = f.outputImage?.transformed(by: .init(scaleX: 12, y: 12)), let c = CIContext().createCGImage(b, from: b.extent) else { return nil }
        return NSImage(cgImage: c, size: .init(width: 200, height: 200))
    }
    private var gekoppeld: Bool { m.iphone.geheim != nil && m.iphone.contact != nil }
    private static func toen(_ d: Date) -> String { d.formatted(.relative(presentation: .named)) }
    private var stand: String {
        if let s = m.iphone.storing { return "Ontvangen lukt nu niet. Manollo probeert het vanzelf opnieuw. (\(s))" }
        if let l = m.iphone.laatste { return "Laatste opname binnengekomen: \(Self.toen(l))." }
        return "Je Mac moet aanstaan, Manollo moet open zijn en je iPhone moet op hetzelfde netwerk zitten."
    }
    private func laatZien() { do { try m.iphone.koppel(); withAnimation(Veer.vlot) { toon = true } } catch { m.fout = error.localizedDescription } }
    var body: some View {
        Form {
            if kluis == nil { Section { Text("Maak eerst een kluis. Daarna kun je je iPhone koppelen.").foregroundStyle(.secondary) } }
            else if toon, let code {
                Section {
                    VStack(spacing: 16) {
                        Image(nsImage: code).interpolation(.none).resizable().frame(width: 200, height: 200).padding(4).background(.white, in: .rect(cornerRadius: 12)).accessibilityLabel("Code om je iPhone te koppelen")
                        Text("Open Manollo op je iPhone, tik op Koppel je Mac en richt de camera op deze code.").multilineTextAlignment(.center)
                        Text("Wie deze code scant kan opnames inleveren. Lezen kan pas als jij dat hier goedkeurt. De code verdwijnt na twee minuten.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Verberg code") { withAnimation(Veer.vlot) { toon = false } }
                    }.frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                .task { try? await Task.sleep(for: .seconds(120)); if !Task.isCancelled { toon = false } }
                // Zodra de iPhone zich meldt is de code niet meer nodig.
                .onChange(of: m.iphone.contact) { withAnimation(Veer.vlot) { toon = false } }
            } else {
                Section {
                    if gekoppeld {
                        Toggle(isOn: .init(get: { m.iphone.aan }, set: { m.iphone.zet($0) })) { Text("Opnames vanzelf ontvangen"); Text(m.iphone.aan ? stand : "Opnames blijven op je iPhone staan.") }
                        LabeledContent { HStack { Button("Toon code") { laatZien() }; Button("Ontkoppel…") { weg = true } } } label: { Text("iPhone gekoppeld"); if let c = m.iphone.contact { Text("Laatst gezien: \(Self.toen(c)).") } }
                    } else {
                        LabeledContent { Button("Toon code") { laatZien() } } label: { Text("Koppel je iPhone"); Text("Opnames van je iPhone gaan daarna vanzelf naar deze Mac, over je eigen netwerk. Je iPhone krijgt je wachtwoord niet.") }
                    }
                }
            }
            if gekoppeld, !toon {
                Section {
                    if let v = m.iphone.verzoek {
                        LabeledContent { Button("Bekijk…") { m.vraagLezer() }.disabled(!m.isOpen) } label: { Text("\(v.naam) wil je gesprekken lezen"); Text(m.isOpen ? "Vergelijk eerst de code." : "Ontgrendel Manollo om toestemming te geven.") }
                    }
                    if let l = m.iphone.lezer {
                        LabeledContent { Button("Stop…") { stop = true }.disabled(!m.isOpen) } label: { Text("\(l.naam) mag je gesprekken lezen"); Text("De tekst van alle gesprekken, versleuteld en achter Face ID. Geluid blijft op je Mac.") }
                    } else if m.iphone.verzoek == nil {
                        LabeledContent { EmptyView() } label: { Text("Gesprekken lezen op je iPhone"); Text("Staat uit. Tik op je iPhone op Lees je gesprekken, en keur het hier goed.") }
                    }
                }
            }
            if m.iphone.wachtOpToestemming {
                Section {
                    LabeledContent { Button("Open Systeeminstellingen") { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(u) } } } label: { Text("Je iPhone kan deze Mac nog niet vinden"); Text("Zet Manollo aan bij Privacy en beveiliging, Lokaal netwerk.") }
                }
            }
            Section {
                LabeledContent { Button("Voeg toe…") { m.kiesOpname() } } label: { Text("Opname met AirDrop"); Text("Voor als je iPhone en Mac niet op hetzelfde netwerk zitten. Kies hier het bestand uit Downloads.") }
            }
        }.formStyle(.grouped)
        .onDisappear { toon = false }
        .alert("iPhone ontkoppelen?", isPresented: $weg) { Button("Ontkoppel", role: .destructive) { m.iphone.ontkoppel(m.archief) }; Button("Annuleer", role: .cancel) {} } message: { Text("Je iPhone kan dan niets meer sturen en krijgt niets nieuws." + (m.iphone.lezer == nil ? "" : " Gesprekken die er al op staan, blijven daar achter Face ID. Wil je die weg hebben, kies dan eerst Stop bij het lezen.") + " Opnames die nog op je iPhone staan, blijven daar.") }
        .alert("Gesprekken van je iPhone halen?", isPresented: $stop) { Button("Haal weg", role: .destructive) { m.stopLezen() }; Button("Annuleer", role: .cancel) {} } message: { Text("De tekst verdwijnt van je iPhone zodra die weer contact heeft met je Mac. Op je Mac verandert niets. Opnemen blijft werken.") }
    }
}
