import Foundation
import CryptoKit

/// Versleuteld audiobestand: kop van 22 bytes, daarna blokken van 64 KiB met elk een eigen controlecode (ChaCha20-Poly1305).
/// Elk bestand heeft een eigen willekeurige sleutel, dus het bloknummer volstaat als nonce. Het laatste blok is gemerkt:
/// een afgekapt bestand, een omgewisseld blok of een gewijzigde byte valt altijd op.
package enum AudioVorm {
    package static let merk = Data("GSPA01".utf8)
    package static let kop = 22
    package static let blok = 65536
    package static func nonce(_ i: Int) throws -> ChaChaPoly.Nonce {
        var d = Data(count: 4); withUnsafeBytes(of: UInt64(i).littleEndian) { d.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: d)
    }
    package static func extra(_ kop: Data, _ i: Int, laatste: Bool) -> Data {
        var d = kop; withUnsafeBytes(of: UInt64(i).littleEndian) { d.append(contentsOf: $0) }
        d.append(laatste ? 1 : 0); return d
    }
}

/// Schrijft binnenkomende audio meteen versleuteld weg; er staat nooit een leesbare versie op schijf.
public final class AudioSchrijver {
    public let sleutel: Data
    public private(set) var lengte = 0
    public private(set) var begin = Data()
    private let k: SymmetricKey, kop: Data, h: FileHandle
    private var rest = Data(), i = 0

    public init(_ url: URL) throws {
        k = SymmetricKey(size: .bits256)
        sleutel = k.withUnsafeBytes { Data($0) }
        kop = AudioVorm.merk + Toeval.bytes(16)
        guard FileManager.default.createFile(atPath: url.path, contents: kop, attributes: [.posixPermissions: 0o600]) else {
            throw Fout("Audiobestand aanmaken mislukt.")
        }
        h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
    }

    public func voegToe(_ d: Data) throws {
        if begin.count < 16 { begin.append(d.prefix(16 - begin.count)) }
        lengte += d.count
        rest.append(d)
        while rest.count > AudioVorm.blok {
            try schrijf(Data(rest.prefix(AudioVorm.blok)), laatste: false)
            rest = Data(rest.dropFirst(AudioVorm.blok))
        }
    }

    public func sluit() throws {
        try schrijf(rest, laatste: true); rest = Data()
        try h.synchronize(); try h.close()
    }

    private func schrijf(_ d: Data, laatste: Bool) throws {
        let b = try ChaChaPoly.seal(d, using: k, nonce: AudioVorm.nonce(i), authenticating: AudioVorm.extra(kop, i, laatste: laatste))
        try h.write(contentsOf: b.ciphertext + b.tag); i += 1
    }
}

/// Leest willekeurige stukken, zodat de speler kan spoelen zonder het hele bestand te ontsleutelen.
public final class AudioLezer: @unchecked Sendable {
    public let lengte: Int
    private let k: SymmetricKey, kop: Data, h: FileHandle, blokken: Int, slot = NSLock()
    private var bewaard: (Int, Data)?

    public init(_ url: URL, sleutel: Data) throws {
        h = try FileHandle(forReadingFrom: url)
        k = SymmetricKey(data: sleutel)
        let totaal = Int(try h.seekToEnd())
        try h.seek(toOffset: 0)
        kop = try h.read(upToCount: AudioVorm.kop) ?? Data()
        let lijf = totaal - AudioVorm.kop, vol = AudioVorm.blok + 16
        guard kop.count == AudioVorm.kop, kop.prefix(6) == AudioVorm.merk, lijf >= 16 else { throw Fout("Dit audiobestand is beschadigd.") }
        blokken = (lijf + vol - 1) / vol
        lengte = lijf - blokken * 16
    }

    deinit { try? h.close() }

    private func blok(_ i: Int) throws -> Data {
        if let b = bewaard, b.0 == i { return b.1 }
        let vol = AudioVorm.blok + 16
        try h.seek(toOffset: UInt64(AudioVorm.kop + i * vol))
        guard let d = try h.read(upToCount: vol), d.count >= 16 else { throw Fout("Dit audiobestand is afgekapt.") }
        let box = try ChaChaPoly.SealedBox(nonce: AudioVorm.nonce(i), ciphertext: d.dropLast(16), tag: d.suffix(16))
        guard let uit = try? ChaChaPoly.open(box, using: k, authenticating: AudioVorm.extra(kop, i, laatste: i == blokken - 1))
        else { throw Fout("Dit audiobestand is beschadigd of afgekapt.") }
        bewaard = (i, uit)
        return uit
    }

    public func lees(vanaf: Int, aantal: Int) throws -> Data {
        slot.lock(); defer { slot.unlock() }
        var uit = Data(), pos = max(0, vanaf)
        let eind = min(lengte, pos + max(0, aantal))
        while pos < eind {
            let b = try blok(pos / AudioVorm.blok), o = pos % AudioVorm.blok
            let n = min(b.count - o, eind - pos)
            guard n > 0 else { throw Fout("Dit audiobestand is beschadigd.") }
            uit.append(b.subdata(in: (b.startIndex + o)..<(b.startIndex + o + n))); pos += n
        }
        return uit
    }

    /// Elk blok controleren.
    public func controleer() throws { slot.lock(); defer { slot.unlock() }; for i in 0..<blokken { _ = try blok(i) } }

    /// Onversleuteld wegschrijven naar een plek die de gebruiker zelf koos.
    public func exporteer(_ doel: URL) throws {
        guard FileManager.default.createFile(atPath: doel.path, contents: nil) else { throw Fout("Opslaan op deze plek lukt niet.") }
        let u = try FileHandle(forWritingTo: doel); defer { try? u.close() }
        var p = 0
        while p < lengte { let d = try lees(vanaf: p, aantal: 1 << 20); try u.write(contentsOf: d); p += d.count }
    }
}

public enum AudioSoort {
    /// Het soort bestand uit de eerste bytes; nil als macOS het niet kan afspelen.
    public static func uti(_ b: Data) -> String? {
        let a = [UInt8](b)
        guard a.count >= 12 else { return nil }
        if a[0] == 0xFF && a[1] & 0xF6 == 0xF0 { return opname }
        if a.starts(with: Array("ID3".utf8)) || (a[0] == 0xFF && a[1] & 0xE0 == 0xE0 && a[1] & 0x06 != 0) { return "public.mp3" }
        if Array(a[4..<8]) == Array("ftyp".utf8) { return Array(a[8..<11]) == Array("M4A".utf8) ? "com.apple.m4a-audio" : "public.mpeg-4" }
        if a.starts(with: Array("RIFF".utf8)) { return "com.microsoft.waveform-audio" }
        return nil
    }
    public static func extensie(_ uti: String) -> String {
        ["public.mp3": "mp3", "com.apple.m4a-audio": "m4a", "public.mpeg-4": "mp4", "com.microsoft.waveform-audio": "wav", opname: "aac"][uti] ?? "audio"
    }
}
