import AVFoundation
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

