import Foundation

/// Een Claude die nu met Manollo verbonden is. Zonder inhoud: alleen welk programma het is en hoe het is aangesloten.
public struct Claudecontact: Codable, Sendable, Hashable {
    public enum Klant: String, Codable, Sendable { case app, code }
    public let klant: Klant, extensie: Bool
    public init(klant: Klant, extensie: Bool) { self.klant = klant; self.extensie = extensie }
    /// Hoe het programma zichzelf noemt als het verbinding maakt.
    public init(naam: String, extensie: Bool) { self.init(klant: naam.lowercased().contains("code") ? .code : .app, extensie: extensie) }
}

/// Of Claude bij Manollo kan, en zo niet, wat er mist.
public struct Verbindingscontrole: Sendable {
    public enum Uitkomst: Sendable { case goed, letop, niet }
    public enum Doe: Sendable { case installeer, kopieer, niets }
    public struct Regel: Sendable { public let uitkomst: Uitkomst, tekst: String, doe: Doe }

    public var stand = Claudetoegang.Stand.uit
    /// De app staat op een vaste plek en niet op een schijfkopie of in een tijdelijke map van macOS.
    public var vastePlek = true
    public var poort = true
    public var aanwezig = true, open = true
    public var nu: [Claudecontact] = []
    /// Wanneer een programma voor het laatst verbonden was, als tekst: "gisteren om 10:00".
    public var laatst: [Claudecontact.Klant: String] = [:]
    /// Er meldde zich een hulpprogramma dat niet bij deze versie hoort.
    public var ander = false
    public init() {}

    public static let opnieuw = "Sluit Claude helemaal af en open hem opnieuw."
    /// Of een pad blijft bestaan. macOS start een app uit Downloads soms vanaf een tijdelijke plek.
    public static func vast(_ pad: String) -> Bool { !pad.contains("/AppTranslocation/") && !pad.hasPrefix("/Volumes/") }

    private var hapert: String? {
        if !vastePlek { return "Zet Manollo eerst in de map Programma's en open de app daar." }
        if !poort { return "Manollo kan nu niets ontvangen van Claude. Sluit Manollo af en open de app opnieuw." }
        return nil
    }
    private func verbonden(_ t: String = "Verbonden.") -> Regel { stand == .uit ? .init(uitkomst: .letop, tekst: "Verbonden, maar Claude mag nog niets zien. Kies hierboven Alleen lezen.", doe: .niets) : .init(uitkomst: .goed, tekst: t, doe: .niets) }

    public var app: Regel {
        let n = nu.filter { $0.klant == .app }
        if n.contains(where: \.extensie) {
            return n.contains { !$0.extensie } ? .init(uitkomst: .letop, tekst: "Dubbel aangesloten. Haal de oude regel gesprekken weg bij Claude, Instellingen, Ontwikkelaar, Configuratie bewerken.", doe: .niets) : verbonden()
        }
        if !n.isEmpty { return verbonden("Verbonden via het configuratiebestand. De extensie is dan niet nodig.") }
        if let h = hapert { return .init(uitkomst: .niet, tekst: h, doe: .niets) }
        if !aanwezig { return .init(uitkomst: .niet, tekst: "De Claude-app staat niet op deze Mac.", doe: .niets) }
        if ander, open { return .init(uitkomst: .niet, tekst: "Claude gebruikt nog een oudere versie van Manollo. " + Self.opnieuw, doe: .installeer) }
        guard let l = laatst[.app] else { return .init(uitkomst: .niet, tekst: "Nog niet aangesloten. Claude vraagt om je akkoord als je op Installeer klikt.", doe: .installeer) }
        if !open { return .init(uitkomst: .letop, tekst: "Claude is niet open. Laatst verbonden: \(l).", doe: .niets) }
        return .init(uitkomst: .niet, tekst: "Claude is open, maar niet verbonden. \(Self.opnieuw) Helpt dat niet, installeer de extensie dan opnieuw.", doe: .installeer)
    }
    public var code: Regel {
        if nu.contains(where: { $0.klant == .code }) { return verbonden() }
        if let h = hapert { return .init(uitkomst: .niet, tekst: h, doe: .niets) }
        if let l = laatst[.code] { return .init(uitkomst: .letop, tekst: "Nu niet verbonden. Laatst: \(l). Claude Code maakt verbinding als je een nieuw gesprek begint.", doe: .kopieer) }
        return .init(uitkomst: .niet, tekst: "Nog niet aangesloten. Plak de opdracht een keer in Terminal.", doe: .kopieer)
    }
}

/// De extensie voor de Claude-app: een zip met een beschrijving. Het programma zelf blijft in Manollo, zodat het met de app mee vernieuwt.
public enum Claudeextensie {
    public static func maak(naam: String, versie: String, hulp: String, icoon: Data?) throws -> Data {
        let kort = naam.lowercased().replacingOccurrences(of: " ", with: "-")
        var m: [String: Any] = ["manifest_version": "0.3", "name": kort, "display_name": naam, "version": versie, "description": "Zoek en lees je overleggen in \(naam), op deze Mac.",
            "long_description": "Claude leest alleen wat jij in \(naam) toestaat. Daar kies je ook of Claude iets mag wijzigen. Wat Claude opvraagt, gaat naar Anthropic om je vraag te beantwoorden.",
            "author": ["name": "Manollo"], "tools_generated": true, "compatibility": ["platforms": ["darwin"]],
            "server": ["type": "binary", "entry_point": "start", "mcp_config": ["command": hulp, "args": ["extensie"], "env": [:] as [String: String]] as [String: Any]] as [String: Any]]
        if icoon != nil { m["icon"] = "icon.png" }
        let start = "#!/bin/sh\nexec '\(hulp.replacingOccurrences(of: "'", with: "'\\''"))' extensie\n"
        return Zip.maak([("manifest.json", try JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), 0o644), ("start", Data(start.utf8), 0o755)] + (icoon.map { [("icon.png", $0, 0o644)] } ?? []))
    }
}

/// Een zipbestand zonder samenpersen; meer is hier niet nodig.
enum Zip {
    private static let tabel: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc(_ d: Data) -> UInt32 { ~d.reduce(~UInt32(0)) { tabel[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) } }
    static func maak(_ bestanden: [(String, Data, Int)]) -> Data {
        var uit = Data(), lijst = Data()
        func twee(_ d: inout Data, _ v: Int) { d.append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)]) }
        func vier(_ d: inout Data, _ v: Int) { twee(&d, v & 0xffff); twee(&d, v >> 16 & 0xffff) }
        for (naam, inhoud, recht) in bestanden {
            let n = Data(naam.utf8), c = Int(crc(inhoud)), plek = uit.count
            // Datum 1 januari 2026, zodat dezelfde inhoud hetzelfde bestand geeft.
            func kop(_ d: inout Data) { twee(&d, 20); twee(&d, 0x800); twee(&d, 0); twee(&d, 0); twee(&d, 46 << 9 | 1 << 5 | 1); vier(&d, c); vier(&d, inhoud.count); vier(&d, inhoud.count); twee(&d, n.count); twee(&d, 0) }
            vier(&uit, 0x0403_4b50); kop(&uit); uit.append(n); uit.append(inhoud)
            vier(&lijst, 0x0201_4b50); twee(&lijst, 3 << 8 | 20); kop(&lijst); twee(&lijst, 0); twee(&lijst, 0); twee(&lijst, 0); vier(&lijst, (0o100000 | recht) << 16); vier(&lijst, plek); lijst.append(n)
        }
        let begin = uit.count; uit.append(lijst)
        vier(&uit, 0x0605_4b50); twee(&uit, 0); twee(&uit, 0); twee(&uit, bestanden.count); twee(&uit, bestanden.count); vier(&uit, lijst.count); vier(&uit, begin); twee(&uit, 0)
        return uit
    }
}
