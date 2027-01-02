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

/// Dichtmaken voor de kluis met alleen de openbare sleutel (HPKE, X25519). Wie dichtmaakt, kan het daarna zelf niet meer openen.
public enum Zegel {
    package static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    package static let info = Data("gesprekken/postvak/1".utf8)

    /// Kenmerken van buiten worden bestandsnamen: alleen letters, cijfers en streepjes.
    public static func veilig(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
    public static func maak(_ p: Pakket, openbaar: Data) throws -> Data {
        guard veilig(p.bronId) else { throw Fout("Een gesprek heeft een onbruikbaar kenmerk.") }
        var s = try HPKE.Sender(recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: openbaar), ciphersuite: suite, info: info)
        let ct = try s.seal(JSONEncoder().encode(p), authenticating: Data(p.bronId.utf8))
        return s.encapsulatedKey + ct
    }
}

/// Willekeurige bytes van het systeem.
package enum Toeval { package static func bytes(_ n: Int) -> Data { SymmetricKey(size: .init(bitCount: n * 8)).withUnsafeBytes { Data($0) } } }

/// Fouten met een tekst die je de gebruiker kunt laten zien.
public struct Fout: LocalizedError, Equatable {
    public let tekst: String
    public init(_ tekst: String) { self.tekst = tekst }
    public var errorDescription: String? { tekst }
}
