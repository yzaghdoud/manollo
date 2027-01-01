import AVFoundation
import CryptoKit
import Foundation

/// Schrijft een lopende opname meteen versleuteld weg, als AAC in losse pakketjes. Valt de stroom uit, dan is alles tot dat moment nog te lezen.
/// Je eigen microfoon klinkt iets links en de anderen iets rechts. Zo luistert het prettig en zijn de twee later weer uit elkaar te halen.
public final class Opnamebestand {
    public static let maat = 24_000.0
    static let meng: Float = 0.6, hard: Float = 0.7
    private let s: AudioSchrijver, pcm: AVAudioFormat, aac: AVAudioFormat, naar: AVAudioConverter
    private var om: AVAudioConverter?, omMaat = 0.0
    public private(set) var frames = 0
    public var duur: Double { Double(frames) / Self.maat }
    public var sleutel: Data { s.sleutel }
    public var lengte: Int { s.lengte }

    public init(_ u: URL) throws {
        s = try AudioSchrijver(u)
        pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.maat, channels: 2, interleaved: false)!
        aac = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.maat, AVNumberOfChannelsKey: 2])!
        guard let c = AVAudioConverter(from: pcm, to: aac) else { throw Fout("De opname kan niet worden gemaakt.") }
        c.bitRate = 80_000; naar = c
    }

    /// `mic` en `anderen` zijn even lang, in de maat `hz`.
    public func voegToe(mic: [Float], anderen: [Float], hz: Double) throws {
        let n = min(mic.count, anderen.count); guard n > 0, hz > 0 else { return }
        let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hz, channels: 2, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!; b.frameLength = AVAudioFrameCount(n)
        let l = b.floatChannelData![0], r = b.floatChannelData![1]
        for i in 0..<n {
            l[i] = max(-1, min(1, (mic[i] + Self.meng * anderen[i]) * Self.hard))
            r[i] = max(-1, min(1, (Self.meng * mic[i] + anderen[i]) * Self.hard))
        }
        if hz == Self.maat { try codeer(b); return }
        // Andere microfoon, andere maat: de omzetter opnieuw maken.
        if om == nil || omMaat != hz { om = AVAudioConverter(from: f, to: pcm); omMaat = hz }
        let uit = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(Double(n) * Self.maat / hz) + 64)!
        var op = false, fout: NSError?
        om!.convert(to: uit, error: &fout) { _, st in if op { st.pointee = .noDataNow; return nil }; op = true; st.pointee = .haveData; return b }
        if let fout { throw fout }
        if uit.frameLength > 0 { try codeer(uit) }
    }
    /// Stilte, zodat de tijd blijft kloppen als de microfoon even weg was.
    public func stilte(_ seconden: Double) throws {
        var n = Int(seconden * Self.maat)
        while n > 0 { let k = min(n, 24_000), z = [Float](repeating: 0, count: k); try voegToe(mic: z, anderen: z, hz: Self.maat); n -= k }
    }

    private func codeer(_ b: AVAudioPCMBuffer?) throws {
        frames += Int(b?.frameLength ?? 0)
        var op = false
        while true {
            let u = AVAudioCompressedBuffer(format: aac, packetCapacity: 16, maximumPacketSize: naar.maximumOutputPacketSize); var fout: NSError?
            let r = naar.convert(to: u, error: &fout) { _, st in
                if op || b == nil { st.pointee = b == nil ? .endOfStream : .noDataNow; return nil }
                op = true; st.pointee = .haveData; return b
            }
            if let fout { throw fout }
            for i in 0..<Int(u.packetCount) {
                let p = u.packetDescriptions![i], n = Int(p.mDataByteSize)
                try s.voegToe(Self.kop(n) + Data(bytes: u.data + Int(p.mStartOffset), count: n))
            }
            if r != .haveData || u.packetCount == 0 { break }
        }
    }
    /// De zeven bytes die elk pakketje zelfstandig leesbaar maken (ADTS).
    private static func kop(_ n: Int) -> Data {
        let l = n + 7, maat = 6, ch = 2 // 6 is 24 kHz
        return Data([0xFF, 0xF1, UInt8(1 << 6 | maat << 2 | ch >> 2), UInt8((ch & 3) << 6 | l >> 11), UInt8(l >> 3 & 0xFF), UInt8((l & 7) << 5 | 0x1F), 0xFC])
    }
    public func sluit() throws { try codeer(nil); try s.sluit() }
}

extension AudioSoort { public static let opname = "public.aac-audio" }

/// Begin en einde van een opname in de brievenbus. Alles met de openbare sleutel, dus het werkt ook als de kluis op slot is.
public enum Opnames {
    static let lopend = "lopend"
    public static func nieuweId() -> String { "opname-" + UUID().uuidString.lowercased() }

    /// Legt de sleutel van een lopende opname vast, zodat die na een crash nog te redden is.
    public static func begin(_ p: Pakket, plek: Plek, openbaar: Data) throws {
        try Postvak.leverIn(p, plek: plek, openbaar: openbaar, soort: lopend)
    }
    public static func klaar(_ p: Pakket, plek: Plek, openbaar: Data) throws {
        try Postvak.leverIn(p, plek: plek, openbaar: openbaar); try? FileManager.default.removeItem(at: bestand(p.bronId, plek))
    }
    public static func gooiWeg(_ id: String, plek: Plek) {
        try? FileManager.default.removeItem(at: bestand(id, plek)); try? FileManager.default.removeItem(at: plek.postvak.appendingPathComponent(id + ".gspa"))
    }
    private static func bestand(_ id: String, _ plek: Plek) -> URL { plek.postvak.appendingPathComponent(id + "." + lopend) }
    static func achtergebleven(_ plek: Plek) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: plek.postvak, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == lopend }
    }

    /// Wat er van een afgebroken opname wel op schijf staat, als volledig bestand met een nieuwe sleutel.
    static func red(_ u: URL, sleutel: Data, naar: URL) throws -> AudioSchrijver {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        guard let kop = try h.read(upToCount: AudioVorm.kop), kop.count == AudioVorm.kop, kop.prefix(6) == AudioVorm.merk else { throw Fout("Deze opname is beschadigd.") }
        let k = SymmetricKey(data: sleutel), s = try AudioSchrijver(naar); var i = 0
        while let d = try h.read(upToCount: AudioVorm.blok + 16), d.count > 16 {
            let box = try ChaChaPoly.SealedBox(nonce: AudioVorm.nonce(i), ciphertext: d.dropLast(16), tag: d.suffix(16))
            guard let b = [false, true].lazy.compactMap({ try? ChaChaPoly.open(box, using: k, authenticating: AudioVorm.extra(kop, i, laatste: $0)) }).first else { break }
            try s.voegToe(b); i += 1
        }
        try s.sluit()
        return s
    }
}

extension Archief {
    /// Opnames die door een crash of stroomuitval nooit zijn afgesloten. `behalve` is de opname die nu loopt.
    @discardableResult public func redOpnames(behalve: String?) -> Int {
        var n = 0
        for u in Opnames.achtergebleven(plek) where u.deletingPathExtension().lastPathComponent != behalve {
            let id = u.deletingPathExtension().lastPathComponent, oud = plek.postvak.appendingPathComponent(id + ".gspa"), nieuw = plek.postvak.appendingPathComponent(id + "-gered.gspa")
            // De gewone inlevering ligt er al: dan is alleen het opruimen niet gelukt.
            if FileManager.default.fileExists(atPath: plek.postvak.appendingPathComponent(id + ".gsp").path) { try? FileManager.default.removeItem(at: u); continue }
            do {
                var p = try opent(u); guard let a = p.audio else { continue }
                if FileManager.default.fileExists(atPath: oud.path) {
                    let s = try Opnames.red(oud, sleutel: a.sleutel, naar: nieuw)
                    guard s.lengte > 0 else { Opnames.gooiWeg(id, plek: plek); try? FileManager.default.removeItem(at: nieuw); continue }
                    p.audio = .init(bestand: nieuw.lastPathComponent, sleutel: s.sleutel, lengte: s.lengte, uti: a.uti)
                    if let l = try? AudioLezer(nieuw, sleutel: s.sleutel), let g = try? Geluid(l, uti: a.uti) { p.duur = g.duur; p.einde = p.start.addingTimeInterval(p.duur) }
                    p.meldingen = ["De opname is onverwacht gestopt; alles tot dat moment is bewaard."]
                    try Postvak.leverIn(p, plek: plek, openbaar: KluisMeta.openbaar(plek)); try? FileManager.default.removeItem(at: oud); n += 1
                }
                try FileManager.default.removeItem(at: u)
            } catch { continue } // Blijft liggen; de volgende keer opnieuw proberen.
        }
        return n
    }
    /// Met audio en nog zonder transcript, nieuwste eerst.
    public func nogUitTeSchrijven() throws -> [String] {
        try db.rijen("SELECT id FROM gesprek g WHERE verwijderd IS NULL AND audio_bestand IS NOT NULL AND NOT EXISTS (SELECT 1 FROM alinea WHERE gesprek = g.id) ORDER BY start DESC").map { $0.tekst("id") }
    }
}

/// Beslist uit wie de microfoon en de luidspreker gebruikt of er een gesprek loopt. Alleen rekenwerk.
public struct Overlegwacht: Sendable {
    public struct App: Hashable, Sendable {
        /// Kenmerk van de app zelf, dus niet van een hulpprogramma ervan.
        public let id: String, mic: Bool, geluid: Bool
        public init(id: String, mic: Bool, geluid: Bool) { self.id = id; self.mic = mic; self.geluid = geluid }
    }
    public enum Nieuws: Equatable, Sendable { case begonnen(String), voorbij(String) }
    /// Apps die zijn gemaakt om te bellen: daar is de microfoon alleen al genoeg, en zegt het einde van het geluid dat er is opgehangen.
    static let belapps = ["com.microsoft.teams", "us.zoom.", "com.cisco.webex", "Cisco-Systems.Spark", "net.whatsapp", "com.apple.FaceTime", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "org.whispersystems.signal", "ru.keepcoder.Telegram", "com.skype"]
    private static let browsers = ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]
    /// Apps waar je in vergadert. Bij iets anders wordt eerst gevraagd, want dat kan ook een spel of een geluidsprogramma zijn.
    public static func vergadert(_ id: String) -> Bool { belt(id) || browsers.contains { id.lowercased().hasPrefix($0.lowercased()) } }
    static func belt(_ id: String) -> Bool { belapps.contains { id.lowercased().hasPrefix($0.lowercased()) } }

    public private(set) var bezig: String?
    private var sinds: [String: Double] = [:], stil: Double?, zonderMic: Double?
    public init() {}

    public mutating func kijk(_ apps: [App], op t: Double) -> Nieuws? {
        if let b = bezig {
            let a = apps.first { $0.id == b }, mic = a?.mic ?? false, geluid = a?.geluid ?? false
            stil = mic || geluid ? nil : stil ?? t
            zonderMic = mic ? nil : zonderMic ?? t
            // Dempen kan de microfoon loslaten, dus alleen dat is geen einde. In een browser kan er na het gesprek een filmpje spelen; daar houdt het na drie minuten op.
            if let s = stil, t - s >= 8 { return klaar(b) }
            if !Self.belt(b), let z = zonderMic, t - z >= 180 { return klaar(b) }
            return nil
        }
        // Dicteren gebruikt alleen de microfoon; een gesprek ook het geluid.
        let nu = apps.filter { $0.mic && ($0.geluid || Self.belt($0.id)) }
        sinds = sinds.filter { s in nu.contains { $0.id == s.key } }
        for a in nu where sinds[a.id] == nil { sinds[a.id] = t }
        guard let a = nu.sorted(by: { (Self.belt($0.id) ? 0 : 1, sinds[$0.id]!, $0.id) < (Self.belt($1.id) ? 0 : 1, sinds[$1.id]!, $1.id) }).first(where: { t - sinds[$0.id]! >= 4 }) else { return nil }
        bezig = a.id; stil = nil; zonderMic = nil
        return .begonnen(a.id)
    }
    private mutating func klaar(_ b: String) -> Nieuws { bezig = nil; sinds = [:]; stil = nil; zonderMic = nil; return .voorbij(b) }
}
