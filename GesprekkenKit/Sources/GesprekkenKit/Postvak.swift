import Foundation
import CryptoKit

/// Eén gesprek zoals de importeur het inlevert.
public struct Pakket: Codable, Sendable, Equatable {
    public struct Alinea: Codable, Sendable, Equatable {
        public var start: Double; public var spreker: String; public var tekst: String
        public init(start: Double, spreker: String, tekst: String) { self.start = start; self.spreker = spreker; self.tekst = tekst }
    }
    public struct Actie: Codable, Sendable, Equatable {
        public var id: String?; public var titel: String; public var eigenaar: String?; public var klaar: Bool
        public init(id: String?, titel: String, eigenaar: String?, klaar: Bool) { self.id = id; self.titel = titel; self.eigenaar = eigenaar; self.klaar = klaar }
    }
    public struct Map: Codable, Sendable, Equatable, Hashable {
        public var id: String; public var naam: String
        public init(id: String, naam: String) { self.id = id; self.naam = naam }
    }
    public struct Audio: Codable, Sendable, Equatable {
        public var bestand: String; public var sleutel: Data; public var lengte: Int; public var uti: String?
        public init(bestand: String, sleutel: Data, lengte: Int, uti: String?) { self.bestand = bestand; self.sleutel = sleutel; self.lengte = lengte; self.uti = uti }
    }
    public var bron = "krisp"
    public var bronId: String
    public var titel: String
    public var start: Date
    public var einde: Date?
    public var duur: Double
    public var url: String?
    public var eigenaar: String?
    public var aanwezigen: [String] = []
    public var alineas: [Alinea] = []
    public var notities = ""
    public var eigenNotities = ""
    public var kernpunten: [String] = []
    public var acties: [Actie] = []
    public var mappen: [Map] = []
    public var tags: [String] = []
    public var audio: Audio?
    /// Wat de importeur niet kon ophalen, in gewone taal.
    public var meldingen: [String] = []
    /// Het letterlijke antwoord van de bron, zodat later niets kwijt blijkt te zijn.
    public var ruw = ""
    public init(bronId: String, titel: String, start: Date, duur: Double) { self.bronId = bronId; self.titel = titel; self.start = start; self.duur = duur }
}

/// De brievenbus van de kluis. Inleveren kan met de openbare sleutel; openen alleen met een ontgrendelde kluis (HPKE, X25519).
public enum Postvak {
    static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    static let info = Data("gesprekken/postvak/1".utf8)

    /// Kenmerken van buiten worden bestandsnamen: alleen letters, cijfers en streepjes.
    public static func veilig(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    public static func leverIn(_ p: Pakket, plek: Plek, openbaar: Data) throws { try leverIn(p, plek: plek, openbaar: openbaar, soort: "gsp") }
    static func leverIn(_ p: Pakket, plek: Plek, openbaar: Data, soort: String) throws {
        guard veilig(p.bronId) else { throw Fout("Een gesprek heeft een onbruikbaar kenmerk.") }
        let sleutel = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: openbaar)
        var s = try HPKE.Sender(recipientKey: sleutel, ciphersuite: suite, info: info)
        let ct = try s.seal(JSONEncoder().encode(p), authenticating: Data(p.bronId.utf8))
        try (s.encapsulatedKey + ct).write(to: plek.postvak.appendingPathComponent(p.bronId + "." + soort), options: .atomic)
    }

    public static func wachtend(_ plek: Plek) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: plek.postvak, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "gsp" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func open(_ url: URL, prive: Curve25519.KeyAgreement.PrivateKey) throws -> Pakket {
        let d = try Data(contentsOf: url), id = url.deletingPathExtension().lastPathComponent
        guard d.count > 48 else { throw Fout("Een ingeleverd gesprek is beschadigd.") }
        do {
            var r = try HPKE.Recipient(privateKey: prive, ciphersuite: suite, info: info, encapsulatedKey: Data(d.prefix(32)))
            let p = try JSONDecoder().decode(Pakket.self, from: r.open(Data(d.dropFirst(32)), authenticating: Data(id.utf8)))
            guard p.bronId == id else { throw Fout("kenmerk") }
            return p
        } catch { throw Fout("Een ingeleverd gesprek kon niet worden geopend.") }
    }
}

/// De aanmelding bij een bron, verzegeld naast de kluis. Bewaren kan altijd; teruglezen alleen met een open kluis.
public enum Aanmeldbewijs {
    static let info = Data("gesprekken/aanmelding/1".utf8)
    static func url(_ bron: String, _ plek: Plek) -> URL { plek.map.appendingPathComponent("aanmelding-\(bron).slot") }
    public static func bewaar(_ d: Data, bron: String, plek: Plek) throws {
        guard Postvak.veilig(bron) else { throw Fout("Onbekende bron.") }
        var s = try HPKE.Sender(recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: KluisMeta.openbaar(plek)), ciphersuite: Postvak.suite, info: info)
        let ct = try s.seal(d, authenticating: Data(bron.utf8)); try (s.encapsulatedKey + ct).write(to: url(bron, plek), options: .atomic)
    }
    public static func bestaat(_ bron: String, _ plek: Plek) -> Bool { FileManager.default.fileExists(atPath: url(bron, plek).path) }
    public static func wis(_ bron: String, _ plek: Plek) { try? FileManager.default.removeItem(at: url(bron, plek)) }
    static func open(_ bron: String, _ plek: Plek, prive: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        let d = try Data(contentsOf: url(bron, plek)); guard d.count > 48 else { throw Fout("De aanmelding is beschadigd. Verbind opnieuw.") }
        do { var r = try HPKE.Recipient(privateKey: prive, ciphersuite: Postvak.suite, info: info, encapsulatedKey: Data(d.prefix(32))); return try r.open(Data(d.dropFirst(32)), authenticating: Data(bron.utf8)) }
        catch { throw Fout("De aanmelding is niet te lezen. Verbind opnieuw.") }
    }
}
