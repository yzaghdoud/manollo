import AppKit
import GesprekkenKit

/// Waar de kluis staat. Standaard in de afgeschermde map van de app; of in een map die je zelf koos.
@MainActor enum Bewaarplek {
    struct Weg: LocalizedError { let pad: String; var errorDescription: String? { "De map met je gesprekken is er nu niet: \(pad)" } }
    private static let u = UserDefaults.standard
    static var eigen: Bool { u.data(forKey: "kluisplek") != nil }

    static func vind(proef: Bool) throws -> Plek {
        guard let b = u.data(forKey: "kluisplek") else { return try Plek.standaard(proef: proef) }
        // Nooit terugvallen op een lege nieuwe kluis: dan lijkt alles weg.
        let weg = Weg(pad: u.string(forKey: "kluispad") ?? "onbekend")
        var oud = false
        guard let m = try? URL(resolvingBookmarkData: b, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &oud), m.startAccessingSecurityScopedResource() else { throw weg }
        let p = Plek(map: m); guard p.bestaat else { m.stopAccessingSecurityScopedResource(); throw weg }
        if oud { try? zet(m) }
        try p.maakMappen(); return p
    }
    /// Nil is de standaardplek.
    static func zet(_ m: URL?) throws {
        guard let m else { u.removeObject(forKey: "kluisplek"); u.removeObject(forKey: "kluispad"); return }
        u.set(try m.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: "kluisplek"); u.set(m.path, forKey: "kluispad")
    }
    static func standaard(proef: Bool) throws -> URL { try Plek.basis().appendingPathComponent(proef ? "proefkluis" : "kluis", isDirectory: true) }

    /// De kopie die na een verhuizing nog op de oude plek staat.
    static func onthoudOud(_ p: Plek, eigen: Bool) throws {
        u.set(eigen ? try p.map.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) : Data(), forKey: "oudeplek")
    }
    static func oud(proef: Bool) -> Plek? {
        guard let b = u.data(forKey: "oudeplek") else { return nil }
        if b.isEmpty { return (try? standaard(proef: proef)).map { Plek(map: $0) }.flatMap { Verhuizing.isOpzij($0) ? $0 : nil } }
        var x = false
        guard let m = try? URL(resolvingBookmarkData: b, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &x), m.startAccessingSecurityScopedResource() else { return nil }
        let p = Plek(map: m); return Verhuizing.isOpzij(p) ? p : nil
    }
    static func vergeetOud() { u.removeObject(forKey: "oudeplek") }

    /// Laat een map kiezen en zegt waarom hij niet kan. Nil als je annuleert.
    static func kies(_ tekst: String, knop: String, vanaf: Plek?) throws -> URL? {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.message = tekst; p.prompt = knop
        guard p.runModal() == .OK, let m = p.url else { return nil }
        if let b = Verhuizing.bezwaar(m, vanaf: vanaf) { throw Fout(b) }
        if Verhuizing.twijfel(m) {
            let a = NSAlert(); a.messageText = "Weet je zeker dat deze map alleen op je Mac staat?"; a.informativeText = "Documenten en Bureaublad gaan vaak mee naar iCloud, Google Drive of OneDrive. Je gesprekken blijven versleuteld, maar komen dan wel in de cloud en de kluis kan beschadigd raken."
            a.addButton(withTitle: "Andere map"); a.addButton(withTitle: "Toch deze"); if a.runModal() == .alertFirstButtonReturn { return try kies(tekst, knop: knop, vanaf: vanaf) }
        }
        return m
    }
}
