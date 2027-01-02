import CryptoKit
import Foundation

/// De sleutel van de gesprekken op één iPhone. De Mac maakt hem en geeft hem ingepakt mee; uitpakken kan alleen de beveiligde chip van die iPhone, na Face ID.
public struct Leessleutel: Sendable {
    public struct Fout: LocalizedError { public let errorDescription: String?; init(_ t: String) { errorDescription = t } }
    public let ruw: Data
    public init?(_ d: Data) { guard d.count == 32 else { return nil }; ruw = d }
    public static func nieuw() -> Leessleutel { Leessleutel(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })! }
    private func deel(_ doel: String) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: ruw), info: Data("manollo/lezen/\(doel)/1".utf8), outputByteCount: 32) }
    private static func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }

    // MARK: Inpakken voor de iPhone

    private static let vorm = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    private static func info(_ kluis: Data) -> Data { Data("manollo/leessleutel/1".utf8) + kluis }
    public func ingepakt(voor openbaar: Data, kluis: Data) throws -> Data {
        var s = try HPKE.Sender(recipientKey: P256.KeyAgreement.PublicKey(x963Representation: openbaar), ciphersuite: Self.vorm, info: Self.info(kluis))
        return s.encapsulatedKey + (try s.seal(ruw))
    }
    public static func uitgepakt<K: HPKEDiffieHellmanPrivateKey>(_ d: Data, met prive: K, kluis: Data) throws -> Leessleutel {
        guard d.count == 65 + 48 else { throw Fout("De sleutel voor deze iPhone is niet compleet.") }
        var o = try HPKE.Recipient(privateKey: prive, ciphersuite: vorm, info: info(kluis), encapsulatedKey: Data(d.prefix(65)))
        guard let s = Leessleutel(try o.open(Data(d.dropFirst(65)))) else { throw Fout("De sleutel voor deze iPhone klopt niet.") }; return s
    }

    // MARK: Gesprekken

    /// Aan de naam is niets af te lezen. Het tweede deel verandert zodra de tekst verandert.
    public static func geldig(_ n: String) -> Bool { let b = Array(n.utf8); return b.count == 65 && b[32] == 46 && b.enumerated().allSatisfy { $0 == 32 || (48...57).contains($1) || (97...102).contains($1) } }
    public func dicht(_ g: Leesgesprek) throws -> (naam: String, pak: () throws -> Data) {
        let j = JSONEncoder(); j.outputFormatting = .sortedKeys; let d = try j.encode(g)
        let n = Self.hex(HMAC<SHA256>.authenticationCode(for: Data(g.id.utf8), using: deel("naam")).prefix(16)) + "." + Self.hex(HMAC<SHA256>.authenticationCode(for: d, using: deel("stand")).prefix(16)), k = deel("tekst")
        return (n, { try ChaChaPoly.seal((d as NSData).compressed(using: .lzfse) as Data, using: k, authenticating: Data(n.utf8)).combined })
    }
    public func open(_ naam: String, _ d: Data) throws -> Leesgesprek {
        let p = try ChaChaPoly.open(.init(combined: d), using: deel("tekst"), authenticating: Data(naam.utf8))
        return try JSONDecoder().decode(Leesgesprek.self, from: (p as NSData).decompressed(using: .lzfse) as Data)
    }

    /// Hiermee controleert de iPhone een lijst, ook als hij op slot is. Er is niets mee te lezen.
    public var lijstsleutel: Data { deel("lijst").withUnsafeBytes { Data($0) } }
}

/// Wat er op de iPhone hoort te staan. Alles wat er niet in staat gaat daar weg; daarom telt alleen een lijst van de eigen Mac.
public struct Leeslijst: Codable, Equatable, Sendable {
    public let teller: Int64, namen: [String], uit: Bool, echt: Data
    private static func stof(_ t: Int64, _ n: [String], _ u: Bool) -> Data { Data("\(t) \(u) \(n.joined(separator: " "))".utf8) }
    /// `uit`: lezen op de iPhone is op de Mac uitgezet, dus alles gaat weg.
    public init(teller: Int64, namen: [String], uit: Bool = false, sleutel: Data) {
        self.teller = teller; self.namen = namen; self.uit = uit
        echt = Data(HMAC<SHA256>.authenticationCode(for: Self.stof(teller, namen, uit), using: .init(data: sleutel)))
    }
    public func klopt(_ sleutel: Data) -> Bool { namen.allSatisfy(Leessleutel.geldig) && HMAC<SHA256>.isValidAuthenticationCode(echt, authenticating: Self.stof(teller, namen, uit), using: .init(data: sleutel)) }
}

/// Wat de iPhone kan vragen.
public enum Leesvraag: Codable, Sendable, Equatable {
    /// Mag deze iPhone meelezen? Dat keur je op de Mac goed.
    case meld(openbaar: Data, naam: String)
    case lijst
    case stuk(String)
}
public enum Leesantwoord: Codable, Sendable, Equatable {
    case wacht, geweigerd
    /// Goedgekeurd, met de ingepakte sleutel.
    case goed(Data)
}

public enum Leescode {
    /// Negen cijfers die op iPhone en Mac hetzelfde zijn als niemand ertussen zit. Het rekenen duurt expres even, zodat een ander geen sleutel met dezelfde cijfers kan zoeken.
    public static func cijfers(_ openbaar: Data, kluis: Data) -> String {
        var h = Data(SHA256.hash(data: Data("manollo/code/1".utf8) + kluis + openbaar))
        for _ in 0..<150_000 { h = Data(SHA256.hash(data: h)) }
        let n = String(format: "%09llu", h.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000_000)
        return stride(from: 0, to: 9, by: 3).map { String(n.dropFirst($0).prefix(3)) }.joined(separator: " ")
    }
}
