import Foundation
import CryptoKit

/// De kluis naar een andere map brengen: eerst kopiëren, dan elk bestand vergelijken. Wat er stond blijft staan tot je het zelf weghaalt.
public enum Verhuizing {
    public static let mapnaam = "Gesprekken kluis"
    static let opzij = "kluis.verhuisd.json"

    /// Waarom een map niet geschikt is, in gewone taal. Nil als hij goed is.
    public static func bezwaar(_ map: URL, vanaf: Plek?) -> String? {
        let m = map.resolvingSymlinksInPath().standardizedFileURL, pad = m.path
        let w = try? m.resourceValues(forKeys: [.isUbiquitousItemKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .isDirectoryKey])
        guard w?.isDirectory == true else { return "Deze map bestaat niet meer." }
        if let v = vanaf?.map.resolvingSymlinksInPath().standardizedFileURL.path, pad == v || pad.hasPrefix(v + "/") { return "Kies een map buiten de kluis zelf." }
        if w?.isUbiquitousItem == true || pad.contains("/Library/Mobile Documents") { return "Deze map staat in iCloud. Kies een map die alleen op deze Mac of op een externe schijf staat." }
        if let c = cloud(pad) { return "Deze map wordt gesynchroniseerd met \(c). Kies een map die alleen op deze Mac of op een externe schijf staat." }
        if w?.volumeIsLocal == false { return "Dit is een netwerkschijf. Daar kan de kluis beschadigd raken. Kies een map op deze Mac of op een externe schijf." }
        if w?.volumeIsReadOnly == true || !FileManager.default.isWritableFile(atPath: m.path) { return "In deze map kan Manollo niets bewaren." }
        return nil
    }
    static func cloud(_ pad: String) -> String? {
        let delen = pad.split(separator: "/").map { $0.lowercased() }
        for (n, toon) in [("dropbox", "Dropbox"), ("onedrive", "OneDrive"), ("google drive", "Google Drive"), ("googledrive", "Google Drive"), ("box", "Box"), ("nextcloud", "Nextcloud"), ("icloud drive", "iCloud")] where delen.contains(where: { $0 == n || (n != "box" && ($0.hasPrefix(n + " ") || $0.hasPrefix(n + "-"))) }) { return toon }
        return pad.contains("/Library/CloudStorage/") ? "een clouddienst" : nil
    }
    /// Bureaublad en Documenten gaan vaak ongemerkt mee naar iCloud of Google Drive.
    public static func twijfel(_ map: URL) -> Bool {
        let thuis = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "", p = map.standardizedFileURL.path
        return ["Documents", "Desktop"].contains { p == "\(thuis)/\($0)" || p.hasPrefix("\(thuis)/\($0)/") }
    }

    public static func omvang(_ p: Plek) -> Int { bestanden(p.map).reduce(0) { $0 + $1.1 } }
    private static func bestanden(_ map: URL) -> [(String, Int)] {
        guard let e = FileManager.default.enumerator(atPath: map.path) else { return [] }
        return e.compactMap { $0 as? String }.compactMap { n in
            guard let w = try? FileManager.default.attributesOfItem(atPath: map.appendingPathComponent(n).path), w[.type] as? FileAttributeType == .typeRegular, !n.hasSuffix(".DS_Store") else { return nil }
            return (n, (w[.size] as? Int) ?? 0)
        }.sorted { $0.0 < $1.0 }
    }

    /// Kopieert naar `doel` (dat nog niet mag bestaan) en geeft pas de nieuwe plek terug als elk bestand gelijk is. De kluis moet dicht zijn.
    public static func kopieer(_ van: Plek, naar doel: URL, stap: (Double) -> Void = { _ in }) throws -> Plek {
        let fm = FileManager.default
        guard van.bestaat else { throw Fout("Er is nog geen kluis om te verplaatsen.") }
        // Een lege map met deze naam mag weg; iets anders nooit.
        if fm.fileExists(atPath: doel.path), bestanden(doel).isEmpty { try fm.removeItem(at: doel) }
        guard !fm.fileExists(atPath: doel.path) else { throw Fout("Op deze plek staat al een map met de naam \(doel.lastPathComponent).") }
        let lijst = bestanden(van.map), totaal = lijst.reduce(0) { $0 + $1.1 }
        if let vrij = try? doel.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, vrij < totaal + 1_000_000_000 { throw Fout("Op deze plek is niet genoeg ruimte. Er is \((totaal + 1_000_000_000).formatted(.byteCount(style: .file).locale(Locale(identifier: "nl_NL")))) nodig.") }
        let bezig = doel.deletingLastPathComponent().appendingPathComponent(".\(doel.lastPathComponent)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try Plek(map: bezig).maakMappen(); var klaar = 0
            for (n, g) in lijst {
                let a = van.map.appendingPathComponent(n), b = bezig.appendingPathComponent(n)
                try fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try fm.copyItem(at: a, to: b)
                guard try som(a) == som(b) else { throw Fout("Een bestand kwam niet goed over. Er is niets veranderd.") }
                klaar += g; stap(totaal > 0 ? Double(klaar) / Double(totaal) : 1)
            }
            guard bestanden(van.map).map(\.0) == lijst.map(\.0) else { throw Fout("Er kwam tijdens het verplaatsen iets bij. Probeer het opnieuw.") }
            try fm.moveItem(at: bezig, to: doel)
        } catch { try? fm.removeItem(at: bezig); throw error }
        return Plek(map: doel)
    }
    private static func som(_ u: URL) throws -> SHA256.Digest {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        var s = SHA256()
        while let d = try autoreleasepool(invoking: { try h.read(upToCount: 4 << 20) }), !d.isEmpty { s.update(data: d) }
        return s.finalize()
    }

    /// De oude kluis niet meer laten openen, zodat er nooit twee naast elkaar leven. De bestanden blijven staan.
    public static func zetOpzij(_ oud: Plek) throws { try FileManager.default.moveItem(at: oud.meta, to: oud.map.appendingPathComponent(opzij)) }
    public static func isOpzij(_ oud: Plek) -> Bool { FileManager.default.fileExists(atPath: oud.map.appendingPathComponent(opzij).path) && !oud.bestaat }
    /// Alleen een kluis die na een geslaagde verhuizing opzij staat, en alleen als de nieuwe er echt is.
    public static func ruimOp(_ oud: Plek, nieuw: Plek) throws {
        guard isOpzij(oud), nieuw.bestaat, nieuw.map.standardizedFileURL != oud.map.standardizedFileURL, FileManager.default.fileExists(atPath: nieuw.database.path) else { throw Fout("De oude kopie is niet verwijderd: de nieuwe kluis is niet bereikbaar.") }
        try FileManager.default.removeItem(at: oud.map)
    }
}
