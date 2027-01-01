import CryptoKit
import Foundation
import LocalAuthentication

/// Openen met Touch ID. De mastersleutel staat versleuteld in `touchid.slot`; alleen de beveiligde chip van deze Mac kan hem openen, en die doet dat pas na een vingerafdruk.
/// Komt er een vinger bij of gaat er een af, dan vervalt dit vanzelf en is het wachtwoord weer nodig.
public enum Vinger {
    fileprivate struct Slot: Codable { var sleutel: Data, kop: Data, ct: Data }
    /// Je koos zelf annuleer, of de app brak het af. Dat is geen fout.
    public struct Afgebroken: Error {}
    fileprivate static let soort = HPKE.Ciphersuite(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256)
    private static func bestand(_ p: Plek) -> URL { p.map.appendingPathComponent("touchid.slot") }
    private static func info(_ p: Plek) throws -> Data { Data("gesprekken/touchid/1".utf8) + (try KluisMeta.openbaar(p)) }

    public static var kan: Bool { SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    public static func aan(_ p: Plek) -> Bool { FileManager.default.fileExists(atPath: bestand(p).path) }
    public static func zetUit(_ p: Plek) throws { if aan(p) { try FileManager.default.removeItem(at: bestand(p)) } }

    /// `zonderVinger` is alleen voor tests: die kunnen geen vinger op de sensor leggen.
    public static func zetAan(_ p: Plek, master: Data, zonderVinger: Bool = false) throws {
        var f: Unmanaged<CFError>?
        guard let recht = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, zonderVinger ? .privateKeyUsage : [.privateKeyUsage, .biometryCurrentSet], &f) else { throw Fout("Touch ID kan niet worden ingesteld.") }
        let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: recht)
        var z = try HPKE.Sender(recipientKey: k.publicKey, ciphersuite: soort, info: info(p))
        let ct = try z.seal(master)
        try JSONEncoder().encode(Slot(sleutel: k.dataRepresentation, kop: z.encapsulatedKey, ct: ct)).write(to: bestand(p), options: .atomic)
    }

    /// Wacht op de vinger, dus niet op de hoofdthread. Met `c.invalidate()` breek je het af.
    public static func open(_ p: Plek, _ c: LAContext) throws -> Data {
        guard let d = try? Data(contentsOf: bestand(p)), let s = try? JSONDecoder().decode(Slot.self, from: d) else { throw Fout("Touch ID staat niet aan voor deze kluis.") }
        do {
            let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: s.sleutel, authenticationContext: c)
            var o = try HPKE.Recipient(privateKey: k, ciphersuite: soort, info: info(p), encapsulatedKey: s.kop)
            let m = try o.open(s.ct); guard m.count == 32 else { throw Fout("") }
            return m
        } catch {
            var e: NSError? = error as NSError
            while let x = e { if x.domain == LAErrorDomain, [LAError.userCancel, .systemCancel, .appCancel, .userFallback].map(\.rawValue).contains(x.code) { throw Afgebroken() }; e = x.userInfo[NSUnderlyingErrorKey] as? NSError }
            throw Fout("Touch ID lukte niet. Gebruik je wachtwoord. Is er een vinger bij gekomen of weggehaald? Zet Touch ID dan opnieuw aan bij Instellingen, Kluis.")
        }
    }
}

/// Openen zonder wachtwoord, als je dat zelf zo kiest. De mastersleutel staat ook dan nooit leesbaar op schijf: alleen de beveiligde chip van deze Mac kan hem openen, en alleen als je Mac ontgrendeld is.
/// Het bestand ligt bij de app en niet bij de kluis, dus het gaat niet mee met een kopie of een verhuizing naar een andere schijf.
public enum Vrij {
    private static func bestand(_ p: Plek, _ map: URL) throws -> URL { map.appendingPathComponent("vrij-" + SHA256.hash(data: try KluisMeta.openbaar(p)).prefix(8).map { String(format: "%02x", $0) }.joined() + ".slot") }
    private static func info(_ p: Plek) throws -> Data { Data("gesprekken/vrij/1".utf8) + (try KluisMeta.openbaar(p)) }
    public static var kan: Bool { SecureEnclave.isAvailable }
    public static func aan(_ p: Plek, in map: URL) -> Bool { (try? bestand(p, map)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    public static func zetUit(_ p: Plek, in map: URL) throws { if aan(p, in: map) { try FileManager.default.removeItem(at: bestand(p, map)) } }
    public static func zetAan(_ p: Plek, in map: URL, master: Data) throws {
        guard let recht = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil) else { throw Fout("Dit kan op deze Mac niet.") }
        let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: recht)
        var z = try HPKE.Sender(recipientKey: k.publicKey, ciphersuite: Vinger.soort, info: info(p)); let ct = try z.seal(master)
        try FileManager.default.createDirectory(at: map, withIntermediateDirectories: true)
        var f = try bestand(p, map); try JSONEncoder().encode(Vinger.Slot(sleutel: k.dataRepresentation, kop: z.encapsulatedKey, ct: ct)).write(to: f, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
        var r = URLResourceValues(); r.isExcludedFromBackup = true; try? f.setResourceValues(r)
    }
    public static func open(_ p: Plek, in map: URL) throws -> Data {
        do {
            let s = try JSONDecoder().decode(Vinger.Slot.self, from: Data(contentsOf: bestand(p, map))), k = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: s.sleutel)
            var o = try HPKE.Recipient(privateKey: k, ciphersuite: Vinger.soort, info: info(p), encapsulatedKey: s.kop); let m = try o.open(s.ct)
            guard m.count == 32 else { throw Fout("") }; return m
        } catch { throw Fout("Openen zonder wachtwoord lukte niet. Vul je wachtwoord een keer in.") }
    }
}
