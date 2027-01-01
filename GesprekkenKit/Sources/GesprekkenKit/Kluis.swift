import Foundation
import CryptoKit

/// `kluis.json`: de mastersleutel twee keer versleuteld (wachtwoord en herstelcode), plus de openbare sleutel van het postvak.
public struct KluisMeta: Codable, Sendable {
    public struct Kdf: Codable, Sendable { public var m_kib: UInt32 = 65536; public var t: UInt32 = 3; public var p: UInt32 = 4 }
    public struct Wrap: Codable, Sendable { public var salt: String; public var nonce: String; public var ct: String }
    public var versie = 1
    public var kdf = Kdf()
    public var pw: Wrap
    public var rc: Wrap
    /// Openbare X25519-sleutel: hiermee kan de importeur iets inleveren, maar niets lezen.
    public var postvak: String
    public var aangemaakt: Int

    public static func lees(_ url: URL) throws -> KluisMeta {
        do { return try JSONDecoder().decode(KluisMeta.self, from: Data(contentsOf: url)) }
        catch { throw Fout("kluis.json ontbreekt of is beschadigd.") }
    }

    /// Hiermee kan iedereen in deze app iets inleveren, ook als de kluis op slot is.
    public static func openbaar(_ plek: Plek) throws -> Data {
        guard let d = Data(base64Encoded: try lees(plek.meta).postvak) else { throw Fout("kluis.json is beschadigd.") }
        return d
    }

    func schrijf(_ url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}

/// Waar alles staat. Een map in de gedeelde container van de app en de importeur, buiten iCloud en andere cloudmappen.
public struct Plek: Sendable {
    /// Waar de app zijn mappen heeft. De gedeelde map staat per versie in Info.plist; staat daar bewust niets, dan is het de eigen afgeschermde map van de app.
    public static func basis() throws -> URL {
        guard let groep = Bundle.main.object(forInfoDictionaryKey: "Groep") as? String else { throw Fout("De app weet niet waar de kluis staat.") }
        if groep.isEmpty { return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) }
        guard let c = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groep) else { throw Fout("De gedeelde map van Manollo is niet bereikbaar.") }
        return c
    }
    public let map: URL
    public init(map: URL) { self.map = map }

    /// `proef`: een aparte testkluis, los van de echte.
    public static func standaard(proef: Bool) throws -> Plek {
        let c = try basis()
        let p = Plek(map: c.appendingPathComponent(proef ? "proefkluis" : "kluis", isDirectory: true))
        try p.maakMappen()
        return p
    }

    public var meta: URL { map.appendingPathComponent("kluis.json") }
    public var database: URL { map.appendingPathComponent("gesprekken.db") }
    public var audio: URL { map.appendingPathComponent("audio", isDirectory: true) }
    public var postvak: URL { map.appendingPathComponent("postvak", isDirectory: true) }
    /// Alleen de kenmerken van wat al binnen is, zodat de importeur niets dubbel ophaalt.
    public var binnen: URL { map.appendingPathComponent("binnen.json") }
    /// Hoe de laatste ophaalronde ging, zonder titels.
    public var ronde: URL { map.appendingPathComponent("ronde.json") }
    public var bestaat: Bool { FileManager.default.fileExists(atPath: meta.path) }

    public func maakMappen() throws {
        for m in [map, audio, postvak] {
            try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
}

public enum Kluis {
    static let alfabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let minimaleLengte = 10

    /// Nieuwe kluis. Weigert als er al iets staat: een bestaande kluis wordt nooit overschreven.
    public static func maak(_ plek: Plek, wachtwoord: String) throws -> (master: Data, herstelcode: String) {
        try plek.maakMappen()
        let fm = FileManager.default
        guard !fm.fileExists(atPath: plek.meta.path), !fm.fileExists(atPath: plek.database.path) else {
            throw Fout("Er is al een kluis op deze plek.")
        }
        guard wachtwoord.count >= minimaleLengte else { throw Fout("Kies een wachtwoord van minstens \(minimaleLengte) tekens.") }
        let master = willekeurig(32)
        let code = nieuweCode()
        let prive = Curve25519.KeyAgreement.PrivateKey()
        let kdf = KluisMeta.Kdf()
        let meta = KluisMeta(pw: try wrap(master, geheim: Data(wachtwoord.utf8), kdf: kdf),
                             rc: try wrap(master, geheim: Data(normaliseer(code).utf8), kdf: kdf),
                             postvak: prive.publicKey.rawRepresentation.base64EncodedString(),
                             aangemaakt: Int(Date().timeIntervalSince1970))
        do {
            let db = try Database(pad: plek.database, sleutel: databasesleutel(master), aanmaken: true)
            try Schema.bijwerken(db)
            try db.uitvoeren("INSERT INTO instelling (sleutel, waarde) VALUES ('postvak_prive', ?)", [.blob(prive.rawRepresentation)])
            try meta.schrijf(plek.meta)
        } catch {
            // Alleen wat deze aanroep zelf net heeft gemaakt.
            try? fm.removeItem(at: plek.database)
            throw error
        }
        return (master, code)
    }

    /// Duurt even (Argon2id, 64 MiB): niet op de hoofdthread.
    public static func open(_ plek: Plek, wachtwoord: String) throws -> Data {
        let m = try KluisMeta.lees(plek.meta)
        guard let k = try unwrap(m.pw, geheim: Data(wachtwoord.utf8), kdf: m.kdf) else { throw Fout("Dit wachtwoord klopt niet.") }
        return k
    }

    public static func open(_ plek: Plek, herstelcode: String) throws -> Data {
        let m = try KluisMeta.lees(plek.meta)
        guard let k = try unwrap(m.rc, geheim: Data(normaliseer(herstelcode).utf8), kdf: m.kdf) else { throw Fout("Deze herstelcode klopt niet.") }
        return k
    }

    public static func zetWachtwoord(_ plek: Plek, master: Data, nieuw: String) throws {
        guard nieuw.count >= minimaleLengte else { throw Fout("Kies een wachtwoord van minstens \(minimaleLengte) tekens.") }
        var m = try KluisMeta.lees(plek.meta)
        m.pw = try wrap(master, geheim: Data(nieuw.utf8), kdf: m.kdf)
        try m.schrijf(plek.meta)
    }

    public static func nieuweHerstelcode(_ plek: Plek, master: Data) throws -> String {
        var m = try KluisMeta.lees(plek.meta)
        let code = nieuweCode()
        m.rc = try wrap(master, geheim: Data(normaliseer(code).utf8), kdf: m.kdf)
        try m.schrijf(plek.meta)
        return code
    }

    public static func databasesleutel(_ master: Data) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: master), info: Data("gesprekken/database/1".utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
    }

    public static func normaliseer(_ invoer: String) -> String {
        let an = invoer.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let rest = an.hasPrefix("GESPREKKEN") ? String(an.dropFirst(10)) : an
        return rest.filter { alfabet.contains($0) }
    }

    static func nieuweCode() -> String {
        var rng = SystemRandomNumberGenerator()
        let groepen = (0..<5).map { _ in String((0..<5).map { _ in alfabet.randomElement(using: &rng)! }) }
        return "GESPREKKEN-" + groepen.joined(separator: "-")
    }

    static func willekeurig(_ n: Int) -> Data {
        SymmetricKey(size: .init(bitCount: n * 8)).withUnsafeBytes { Data($0) }
    }

    private static func wrap(_ master: Data, geheim: Data, kdf: KluisMeta.Kdf) throws -> KluisMeta.Wrap {
        let salt = willekeurig(16)
        let s = try Crypto.xchachaSeal(sleutel: Crypto.argon2id(geheim: geheim, salt: salt, mKiB: kdf.m_kib, t: kdf.t, p: kdf.p), plain: master)
        return .init(salt: salt.base64EncodedString(), nonce: s.nonce.base64EncodedString(), ct: s.ct.base64EncodedString())
    }

    private static func unwrap(_ w: KluisMeta.Wrap, geheim: Data, kdf: KluisMeta.Kdf) throws -> Data? {
        guard let salt = Data(base64Encoded: w.salt), let nonce = Data(base64Encoded: w.nonce), let ct = Data(base64Encoded: w.ct)
        else { throw Fout("kluis.json is beschadigd.") }
        let k = try Crypto.argon2id(geheim: geheim, salt: salt, mKiB: kdf.m_kib, t: kdf.t, p: kdf.p)
        guard let m = try? Crypto.xchachaOpen(sleutel: k, nonce: nonce, ct: ct), m.count == 32 else { return nil }
        return m
    }
}
