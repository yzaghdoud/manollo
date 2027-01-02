import Foundation
import Teruglezen

/// Vangt op wat de iPhone over het netwerk stuurt. Vertrouwt niets van buiten: pas als elke byte klopt gaat een opname naar het postvak.
/// Wat half binnen is blijft liggen, zodat de iPhone later verder kan waar hij was.
public actor Inleverbak {
    private let map: URL, plek: @Sendable () async -> Plek?, lezen: Leesbak?
    private var open: [Data: Int64] = [:]
    /// Ruim een dag geluid is nog geen 1 GB.
    private static let grootst: Int64 = 2 << 30
    private var gehad: [String] { get { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: map.appendingPathComponent("gehad.json")))) ?? [] } set { try? JSONEncoder().encode(Array(newValue.suffix(500))).write(to: map.appendingPathComponent("gehad.json"), options: .atomic) } }

    public init(map: URL, lezen: Leesbak? = nil, plek: @escaping @Sendable () async -> Plek?) {
        self.map = map; self.plek = plek; self.lezen = lezen; let fm = FileManager.default
        try? fm.createDirectory(at: map, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Halve opnames waar niemand meer op terugkomt.
        for u in (try? fm.contentsOfDirectory(at: map, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where u.pathExtension == "deel" {
            if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < Date(timeIntervalSinceNow: -30 * 86400) { try? fm.removeItem(at: u) }
        }
    }
    /// Wat de iPhone wil lezen. Er gaat alleen uit wat al voor die iPhone is dichtgemaakt.
    public func lees(_ v: Leesvraag) -> Data? { lezen?.antwoord(v) }
    private static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
    private func deel(_ som: Data) -> URL { map.appendingPathComponent(Self.hex(som) + ".deel") }
    private func lengte(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }

    public func begin(_ v: Inlevering.Vraag) async -> (Inlevering.Antwoord, Int64) {
        guard Zegel.veilig(v.id), v.som.count == 32, v.grootte > 52, v.grootte <= Self.grootst else { return (.beschadigd, 0) }
        guard let p = await plek(), let o = try? KluisMeta.openbaar(p) else { return (.nietNu, 0) }
        guard v.kluis == Inlevering.kenmerk(o) else { return (.andereKluis, 0) }
        if gehad.contains(Self.hex(v.som)) { return (.klaar, 0) }
        let u = deel(v.som); var n = lengte(u); if n > v.grootte { try? FileManager.default.removeItem(at: u); n = 0 }
        // Even staan er twee: wat binnenkomt en wat naar het postvak gaat.
        let vrij = (try? map.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard vrij > v.grootte * 2 + 500_000_000 else { return (.vol, 0) }
        if !FileManager.default.fileExists(atPath: u.path), !FileManager.default.createFile(atPath: u.path, contents: nil, attributes: [.posixPermissions: 0o600]) { return (.nietNu, 0) }
        open[v.som] = v.grootte; return (.gaVerder, n)
    }
    public func stuk(_ som: Data, _ vanaf: Int64, _ d: Data) -> Bool {
        guard let groot = open[som], case let u = deel(som), lengte(u) == vanaf, Int64(d.count) <= groot - vanaf else { return false }
        do { let h = try FileHandle(forWritingTo: u); defer { try? h.close() }; try h.seekToEnd(); try h.write(contentsOf: d); return true } catch { return false }
    }
    public func einde(_ som: Data) async -> Inlevering.Antwoord {
        guard let groot = open[som], case let u = deel(som), lengte(u) == groot else { return .nietNu }
        guard let p = await plek(), let o = try? KluisMeta.openbaar(p) else { return .nietNu }
        func weg(_ a: Inlevering.Antwoord) -> Inlevering.Antwoord { open[som] = nil; try? FileManager.default.removeItem(at: u); return a }
        guard let k = try? Inlevering.kop(u), (try? Inlevering.Vraag(u))?.som == som else { return weg(.beschadigd) }
        guard k.kluis == Inlevering.kenmerk(o) else { return weg(.andereKluis) }
        do { try Ontvangst.neemAan(u, plek: p) }
        catch let f as Fout { _ = f; return weg(.beschadigd) }
        catch { return .nietNu } // De schijf werkt even niet mee; wat er is blijft liggen.
        gehad.append(Self.hex(som)); return weg(.klaar)
    }
}
