import Foundation
import CryptoKit
import CArgon2

/// Fouten met een tekst die je de gebruiker kunt laten zien.
public struct Fout: LocalizedError, Equatable {
    public let tekst: String
    public init(_ tekst: String) { self.tekst = tekst }
    public var errorDescription: String? { tekst }
}

/// Argon2id en XChaCha20-Poly1305, overgenomen uit DossierKit.
enum Crypto {
    static func argon2id(geheim: Data, salt: Data, mKiB: UInt32, t: UInt32, p: UInt32) throws -> Data {
        var uit = Data(count: 32)
        let rc = uit.withUnsafeMutableBytes { o in
            geheim.withUnsafeBytes { g in
                salt.withUnsafeBytes { s in
                    argon2id_hash_raw(t, mKiB, p, g.baseAddress, geheim.count, s.baseAddress, salt.count, o.baseAddress, 32)
                }
            }
        }
        guard rc == ARGON2_OK.rawValue else { throw Fout("Sleutelafleiding mislukt (\(rc)).") }
        return uit
    }

    /// XChaCha20-Poly1305 = ChaCha20-Poly1305 met een subsleutel uit HChaCha20 (eerste 16 bytes van de nonce)
    /// en als nonce vier nullen plus de laatste 8 bytes. Ciphertekst en tag achter elkaar, zoals RustCrypto.
    static func xchachaOpen(sleutel: Data, nonce: Data, ct: Data) throws -> Data {
        guard sleutel.count == 32, nonce.count == 24, ct.count >= 16 else { throw Fout("Versleutelde gegevens kloppen niet.") }
        let sub = hchacha20(sleutel: sleutel, nonce: nonce.prefix(16))
        let box = try ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: Data(count: 4) + nonce.suffix(8)),
                                           ciphertext: ct.dropLast(16), tag: ct.suffix(16))
        return try ChaChaPoly.open(box, using: SymmetricKey(data: sub))
    }

    static func xchachaSeal(sleutel: Data, plain: Data) throws -> (nonce: Data, ct: Data) {
        var nonce = Data(count: 24)
        _ = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 24, $0.baseAddress!) }
        let sub = hchacha20(sleutel: sleutel, nonce: nonce.prefix(16))
        let box = try ChaChaPoly.seal(plain, using: SymmetricKey(data: sub), nonce: ChaChaPoly.Nonce(data: Data(count: 4) + nonce.suffix(8)))
        return (nonce, box.ciphertext + box.tag)
    }

    /// HChaCha20 (draft-irtf-cfrg-xchacha, 2.2): 20 rondes over sleutel + 16 bytes nonce, uitvoer woorden 0–3 en 12–15.
    static func hchacha20(sleutel: Data, nonce: Data) -> Data {
        func le(_ d: Data, _ i: Int) -> UInt32 {
            let b = [UInt8](d)
            return UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
        }
        var s: [UInt32] = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574]
        for i in 0..<8 { s.append(le(sleutel, i * 4)) }
        let n = Data(nonce)
        for i in 0..<4 { s.append(le(n, i * 4)) }
        func qr(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            s[a] &+= s[b]; s[d] ^= s[a]; s[d] = s[d] << 16 | s[d] >> 16
            s[c] &+= s[d]; s[b] ^= s[c]; s[b] = s[b] << 12 | s[b] >> 20
            s[a] &+= s[b]; s[d] ^= s[a]; s[d] = s[d] << 8 | s[d] >> 24
            s[c] &+= s[d]; s[b] ^= s[c]; s[b] = s[b] << 7 | s[b] >> 25
        }
        for _ in 0..<10 {
            qr(0, 4, 8, 12); qr(1, 5, 9, 13); qr(2, 6, 10, 14); qr(3, 7, 11, 15)
            qr(0, 5, 10, 15); qr(1, 6, 11, 12); qr(2, 7, 8, 13); qr(3, 4, 9, 14)
        }
        var uit = Data(capacity: 32)
        for w in [s[0], s[1], s[2], s[3], s[12], s[13], s[14], s[15]] {
            withUnsafeBytes(of: w.littleEndian) { uit.append(contentsOf: $0) }
        }
        return uit
    }
}
