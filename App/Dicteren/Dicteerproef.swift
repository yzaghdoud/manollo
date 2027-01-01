#if DEBUG
import AVFoundation
import SwiftUI
import GesprekkenKit
import Spraak

/// Hele keten van toets tot tekst, met computerstemmen uit bestanden. De microfoon en het klembord van de gebruiker blijven buiten beeld.
extension Proef {
    private static func geheugen() -> Int {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Int(i.phys_footprint / 1_048_576)
    }
    private static func lees(_ u: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: u, commonFormat: .pcmFormatFloat32, interleaved: false), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b); return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }
    static func dicteer(_ m: Model, _ ww: String) async {
        let d = m.dicteerder; var mis = 0
        func eis(_ n: String, _ ok: Bool, _ x: String = "") { print(ok ? "goed " : "FOUT ", n, x); if !ok { mis += 1 } }
        func wacht(_ s: Double = 15) async { let e = Date().addingTimeInterval(s); while d.bezig, Date() < e { try? await Task.sleep(for: .milliseconds(10)) } }
        for _ in 0..<50 where gekregen.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        do {
            guard let map = gekregen.first else { throw Fout("geen map met geluid") }
            let wavs = try FileManager.default.contentsOfDirectory(at: map, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            d.aan = true; d.dagen = 30; d.schoon = true; m.wis(dictaten: Set(m.dictaten.map(\.id))); for w in m.woorden { m.wis(woord: w.id) }
            eis("toets werkt", d.toetsWerkt, d.combinatie.naam)
            for w in ["Nieuwenhuizen", "Victor Quintus", "Lindenhuis", "Jorrit Postma", "Marije Rijsterveld", "VVO", "BVO", "DVO", "Oomen", "Silverstone", "SPvE", "Kuijpers", "Zuidvliet", "Van Wijngaarden", "backlog", "stakeholders"] { try m.zet(woord: .init(woord: w)) }
            try m.zet(woord: .init(woord: "Zandvoord", anders: ["Zandvad", "zand oord"])); try m.zet(woord: .init(woord: "SPvE", anders: ["SPV", "SPVR"])); try m.zet(woord: .init(woord: "backlog", anders: ["baklog"])); try m.zet(woord: .init(woord: "stakeholders", anders: ["stakenholders"]))
            var kreeg: String?, op = Date(); d.proefdoel = { kreeg = $0; op = .now; return .geplaatst(zeker: true) }
            func zeg(_ x: [Float]) async -> (String, Double) { kreeg = nil; d.proefgeluid = x; d.ingedrukt(); try? await Task.sleep(for: .milliseconds(330)); let t = Date(); d.losgelaten(); await wacht(); return (kreeg ?? "-", op.timeIntervalSince(t)) }
            print("geheugen voor het laden", geheugen(), "MB"); var tijden: [Double] = []
            for (n, u) in wavs.enumerated() { let (t, s) = await zeg(try lees(u)); if n > 0 { tijden.append(s) }; print(u.deletingPathExtension().lastPathComponent, String(format: "%.2f s", s), "|", t) }
            print("geheugen met model", geheugen(), "MB; traagste na de eerste", String(format: "%.2f s", tijden.max() ?? 0))
            eis("bewaard", m.dictaten.count == wavs.count, "\(m.dictaten.count)")
            let een = try lees(wavs[0])
            // Tikken, vastzetten, afbreken.
            d.proefgeluid = een; kreeg = nil; d.ingedrukt(); d.losgelaten(); eis("na een tik nog even open", d.luistert); try? await Task.sleep(for: .milliseconds(450)); if case .melding = d.staat { eis("een tik geeft uitleg", kreeg == nil) } else { eis("een tik geeft uitleg", false, "\(d.staat)") }
            d.ingedrukt(); d.losgelaten(); d.ingedrukt(); d.losgelaten(); try? await Task.sleep(for: .milliseconds(600)); eis("twee keer tikken zet vast", d.staat == .luistert(vast: true)); d.ingedrukt(); d.losgelaten(); await wacht(); eis("nog een tik is klaar", kreeg?.contains("Nieuwenhuizen") == true)
            kreeg = nil; d.ingedrukt(); try? await Task.sleep(for: .milliseconds(400)); d.breekAf(); eis("Escape breekt af", d.staat == .rust); d.losgelaten(); try? await Task.sleep(for: .milliseconds(800)); eis("na Escape komt er niets", kreeg == nil && d.staat == .rust)
            let (n, _) = await zeg(een); eis("daarna werkt het weer", n.contains("Nieuwenhuizen"))
            for (naam, x) in [("stilte", [Float](repeating: 0, count: 48_000)), ("ruis", (0..<48_000).map { _ in Float.random(in: -0.004...0.004) })] { let (t, _) = await zeg(x); eis("\(naam) geeft geen tekst", t == "-", t) }
            d.proefdoel = { _ in .klaar(.nietGelukt) }; _ = await zeg(een); eis("blijft klaarstaan", d.staat == .klaar(.nietGelukt) && d.laatste != nil); d.sluit()
            d.proefdoel = { kreeg = $0; op = .now; return .geplaatst(zeker: true) }
            d.schoon = false; if let u = wavs.first(where: { $0.lastPathComponent.contains("10") }) { let (t, _) = await zeg(try lees(u)); eis("opschonen uit laat herhaling staan", t.lowercased().contains("ik wil ik wil"), t) }; d.schoon = true
            // Op slot.
            let voor = m.dictaten.count; m.vergrendel(); eis("op slot: oude dictaten weg", m.dictaten.isEmpty && d.laatste == nil)
            let (s, _) = await zeg(try lees(wavs.first { $0.lastPathComponent.contains("06") } ?? wavs[0])); eis("op slot: dicteren en woordenlijst werken", s.contains("Zandvoord"), s); eis("op slot: niets te zien", m.dictaten.isEmpty)
            await m.ontgrendel(ww, herstel: false); eis("na openen staat het erbij", m.dictaten.count == voor + 1)
            d.dagen = 0; m.ruimDictaten(); eis("niet bewaren wist eigen dictaten", m.dictaten.isEmpty); _ = await zeg(een); let over = try FileManager.default.contentsOfDirectory(atPath: m.plek!.postvak.path); eis("en bewaart niets", m.dictaten.isEmpty && over.allSatisfy { !$0.hasSuffix("gspd") }); d.dagen = 30
            // Lang dictaat, in het tempo van praten.
            if argument("-lang1") != nil {
                let lang = try wavs.flatMap { try lees($0) + [Float](repeating: 0, count: 9600) }; d.proeftempo = true; d.proefgeluid = lang; kreeg = nil; d.ingedrukt(); d.zetVast(); try? await Task.sleep(for: .seconds(Double(lang.count) / 16_000 + 0.3)); let t = Date(); d.stop(); await wacht(); d.proeftempo = false
                print("lang dictaat van", lang.count / 16_000, "s klaar in", String(format: "%.2f s", op.timeIntervalSince(t))); print(kreeg ?? "-")
            }
            // Leren van een verbetering.
            d.proefdoel = { _ in .geplaatst(zeker: true) }; _ = await zeg(een); if let x = m.dictaten.first { m.verbeter(x, x.tekst.replacingOccurrences(of: "offerte", with: "Zwartkruis")); eis("vraagt na een verbetering", m.woordvragen.map(\.woord) == ["Zwartkruis"]); if let v = m.woordvragen.first { m.antwoord(v, ja: true); eis("staat in de lijst, zonder gewoon woord te vervangen", m.woorden.contains { $0.woord == "Zwartkruis" && $0.anders.isEmpty }) } }
            // Klembord, op een eigen klembord.
            let p = NSPasteboard.withUniqueName(); p.clearContents(); let i = NSPasteboardItem(); i.setString("oud", forType: .string); i.setData(Data([1, 2, 3]), forType: .png); i.setString("<b>oud</b>", forType: .html); p.writeObjects([i])
            if let oud = Klembord.bewaar(p) { let w = Plakwaar("nieuw"); w.zet(p); eis("nog niet gehaald", !w.gehaald); eis("plakken levert de tekst", p.string(forType: .string) == "nieuw" && w.gehaald); oud.zetTerug(p); eis("klembord staat terug", p.string(forType: .string) == "oud" && p.data(forType: .png) == Data([1, 2, 3]) && p.string(forType: .html) == "<b>oud</b>") } else { eis("klembord bewaren", false) }
            p.clearContents(); let g = NSPasteboardItem(); g.setString("geheim", forType: .string); g.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")); p.writeObjects([g]); eis("een gekopieerd wachtwoord blijft met rust", Klembord.bewaar(p) == nil); p.releaseGlobally()
            // Typen, naar een eigen venster.
            let v = NSWindow(contentRect: .init(x: 100, y: 100, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false), tv = NSTextView(frame: .init(x: 0, y: 0, width: 400, height: 200)); v.isReleasedWhenClosed = false; v.contentView = tv; tv.isAutomaticTextReplacementEnabled = false; tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
            let echt = Plaatser.stuur; Plaatser.stuur = { e in if let n = NSEvent(cgEvent: e), n.type == .keyDown { tv.interpretKeyEvents([n]) } }; defer { Plaatser.stuur = echt }
            let zin = "Café, 1.250.000 euro (€) op 14 maart: \"ja\" & één 'nee'? 👍🏽 Übermut.\nTweede regel; klaar!"
            for ver in [false, true] { tv.string = ""; v.makeFirstResponder(tv); _ = await Plaatser.typ(zin, ver: ver, zolang: { true }); let uit = tv.string.replacingOccurrences(of: "\u{2028}", with: "\n"); eis("typen\(ver ? " als losse toetsen" : "")", uit == zin, uit == zin ? "" : uit) }
            let k = Toetsen.kaart(); eis("toetsenbord bekend", k["a"]?.0 == 0 && k["A"]?.1 == .maskShift && k["v"] != nil, "\(k.count) tekens"); v.close()
            d.leegNu(); try? await Task.sleep(for: .milliseconds(500)); print("geheugen na vrijgeven", geheugen(), "MB"); eis("model is weg", !d.modelGeladen)
        } catch { eis("proef", false, error.localizedDescription) }
        print(mis == 0 ? "ALLES GOED" : "\(mis) FOUT")
    }
}
#endif
