import CryptoKit
import Foundation

/// Eén opname als los bestand, om met AirDrop naar de Mac te brengen. Alles erin is al versleuteld; hierbuiten staan alleen een kenmerk en voor welke kluis het is.
///
///     merk (6) · soort (1) · kluis (8) · lengte kenmerk (1) · kenmerk · lengte pakket (4) · pakket · geluid · controle (32)
public enum Inlevering {
    public static let extensie = "manollo"
    package static let merk = Data("MNLO01".utf8)
    /// `lopend` is een opname die nooit netjes is gestopt. De Mac haalt er dan uit wat er staat.
    public enum Soort: UInt8, Sendable { case klaar = 0, lopend = 1 }
    public struct Kop: Sendable, Equatable { public let soort: Soort, kluis: Data, id: String; package let pakket: Data, geluid: Int }

    /// Waaraan je herkent voor welke kluis iets is, zonder die open te maken.
    public static func kenmerk(_ openbaar: Data) -> Data { Data(SHA256.hash(data: openbaar).prefix(8)) }

    public static func maak(_ id: String, soort: Soort, pakket: Data, geluid: URL, openbaar: Data, naar doel: URL) throws {
        guard Zegel.veilig(id), pakket.count < 1 << 24 else { throw Fout("Deze opname kan niet worden ingepakt.") }
        let van = try FileHandle(forReadingFrom: geluid); defer { try? van.close() }
        guard FileManager.default.createFile(atPath: doel.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Fout("Er is geen ruimte om de opname in te pakken.") }
        do {
            let h = try FileHandle(forWritingTo: doel); defer { try? h.close() }
            var som = SHA256(), kop = merk; kop.append(soort.rawValue); kop += kenmerk(openbaar); kop.append(UInt8(id.utf8.count)); kop += Data(id.utf8)
            withUnsafeBytes(of: UInt32(pakket.count).littleEndian) { kop.append(contentsOf: $0) }
            kop += pakket; som.update(data: kop); try h.write(contentsOf: kop)
            while let d = try van.read(upToCount: 1 << 20), !d.isEmpty { som.update(data: d); try h.write(contentsOf: d) }
            try h.write(contentsOf: Data(som.finalize())); try h.synchronize()
        } catch { try? FileManager.default.removeItem(at: doel); throw error }
    }

    /// Leest de buitenkant.
    public static func kop(_ u: URL) throws -> Kop {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        let totaal = Int(try h.seekToEnd()); try h.seek(toOffset: 0)
        let mis = Fout("Dit is geen opname van Manollo, of het bestand is niet compleet.")
        func lees(_ n: Int) throws -> Data { guard let d = try h.read(upToCount: n), d.count == n else { throw mis }; return d }
        guard totaal > 52, try lees(6) == merk, let soort = Soort(rawValue: try lees(1)[0]) else { throw mis }
        let kluis = try lees(8), n = Int(try lees(1)[0])
        guard let id = String(data: try lees(n), encoding: .utf8), Zegel.veilig(id) else { throw mis }
        let l = Int(try lees(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard l > 48, l < 1 << 24 else { throw mis }
        let p = try lees(l), g = totaal - 52 - n - l
        guard g >= AudioVorm.kop else { throw mis }
        return .init(soort: soort, kluis: kluis, id: id, pakket: p, geluid: g)
    }

    /// Haalt het geluid eruit en kijkt of elke byte klopt. Klopt er iets niet, dan blijft er niets achter.
    package static func geluid(_ u: URL, _ k: Kop, naar doel: URL) throws {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        guard FileManager.default.createFile(atPath: doel.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Fout("De opname kan niet worden opgeslagen.") }
        do {
            let uit = try FileHandle(forWritingTo: doel); defer { try? uit.close() }
            var som = SHA256(), nog = k.geluid
            som.update(data: try h.read(upToCount: 20 + k.id.utf8.count + k.pakket.count) ?? Data())
            while nog > 0 {
                guard let d = try h.read(upToCount: min(nog, 1 << 20)), !d.isEmpty else { throw Fout("De opname is niet compleet. Zet hem opnieuw over.") }
                som.update(data: d); try uit.write(contentsOf: d); nog -= d.count
            }
            guard try h.read(upToCount: 33) == Data(som.finalize()) else { throw Fout("De opname is onderweg beschadigd geraakt. Zet hem opnieuw over.") }
            try uit.synchronize()
        } catch { try? FileManager.default.removeItem(at: doel); throw error }
    }
}

extension Inlevering {
    /// Waarmee de iPhone een opname aankondigt. `som` is de controle aan het eind van het bestand.
    public struct Vraag: Codable, Sendable, Equatable {
        public let id: String, kluis: Data, som: Data, grootte: Int64
        public init(id: String, kluis: Data, som: Data, grootte: Int64) { self.id = id; self.kluis = kluis; self.som = som; self.grootte = grootte }
        public init(_ u: URL) throws {
            let k = try kop(u), h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
            let n = try h.seekToEnd(); try h.seek(toOffset: n - 32)
            self.init(id: k.id, kluis: k.kluis, som: try h.read(upToCount: 32) ?? Data(), grootte: Int64(n))
        }
    }
    /// Wat de Mac terugzegt. Alleen na `klaar` mag de iPhone de opname als afgeleverd zien.
    public enum Antwoord: UInt8, Sendable { case gaVerder = 0, klaar, nietNu, andereKluis, vol, beschadigd }
}

/// Wat er in de QR-code op de Mac staat: de openbare sleutel van de kluis, de naam van de Mac en het geheim waarmee iPhone en Mac elkaar herkennen.
/// Met dat geheim kun je alleen inleveren, niets lezen.
public struct Koppelcode: Codable, Sendable, Equatable {
    public let sleutel: Data, mac: String
    /// Ontbreekt bij een koppeling van voor versie 0.9.8; dan kan alleen AirDrop.
    public let geheim: Data?
    public init(sleutel: Data, mac: String, geheim: Data?) { self.sleutel = sleutel; self.mac = String(mac.prefix(60)); self.geheim = geheim }
    private static let oud = "MANOLLO1 ", begin = "MANOLLO2 "
    public static func nieuwGeheim() -> Data { Toeval.bytes(32) }
    public var tekst: String { geheim.map { Self.begin + sleutel.base64EncodedString() + " " + $0.base64EncodedString() + " " + mac } ?? Self.oud + sleutel.base64EncodedString() + " " + mac }
    public init?(_ t: String) {
        let nieuw = t.hasPrefix(Self.begin); guard nieuw || t.hasPrefix(Self.oud) else { return nil }
        let d = t.dropFirst(Self.begin.count).split(separator: " ", maxSplits: nieuw ? 2 : 1)
        guard d.count == (nieuw ? 3 : 2), let s = Data(base64Encoded: String(d[0])), s.count == 32, (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: s)) != nil else { return nil }
        var g: Data?
        if nieuw { guard let x = Data(base64Encoded: String(d[1])), x.count == 32 else { return nil }; g = x }
        self.init(sleutel: s, mac: String(d.last!), geheim: g)
    }
}
