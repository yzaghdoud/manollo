import Accelerate
import AVFoundation
import Foundation

/// Haalt uit de microfoon wat de luidsprekers lieten horen. We weten precies wat dat was, dus dit leert alleen nog hoe de kamer klinkt.
/// Een Kalmanfilter in blokken (Kuech e.a., 2014): dat blijft ook goed werken als je door de ander heen praat.
public final class Echo {
    static let blok = 256, n = 512, delen = 32 // 32 blokken van 10,7 ms: ruim 340 ms kamer en vertraging
    /// De microfoon loopt iets achter op het computergeluid, zodat de echo altijd na het origineel komt.
    static let voor = 512
    /// Zoveel tellen loopt de uitvoer achter.
    public static let achter = voor + blok
    private struct Spectrum { var r = [Float](repeating: 0, count: n), i = [Float](repeating: 0, count: n) }
    private let heen = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD)!, terug = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .INVERSE)!
    private var x = [Spectrum](repeating: .init(), count: delen), w = [Spectrum](repeating: .init(), count: delen)
    private var onzeker = [[Float]](repeating: .init(repeating: 1, count: n), count: delen), stem = [Float](repeating: 0, count: n)
    private var vorigeX = [Float](repeating: 0, count: blok), vorigeE = [Float](repeating: 0, count: blok), staart = [Float](repeating: 0, count: blok)
    private var vorigeY = [Float](repeating: 0, count: blok), gain = [Float](repeating: 1, count: n), lek: Float = 0.02, pe = [Float](repeating: 0, count: n), py = [Float](repeating: 0, count: n)
    private var rijM: [Float], rijX: [Float] = []
    private let venster = (0..<n).map { Float(sin(.pi * (Double($0) + 0.5) / Double(n))) }
    public init() { rijM = .init(repeating: 0, count: Self.voor) }
    deinit { vDSP_DFT_DestroySetup(heen); vDSP_DFT_DestroySetup(terug) }

    private func fft(_ a: [Float]) -> Spectrum { var s = Spectrum(); let z = [Float](repeating: 0, count: Self.n); vDSP_DFT_Execute(heen, a, z, &s.r, &s.i); return s }
    private func ifft(_ s: Spectrum) -> [Float] { var u = Spectrum(); vDSP_DFT_Execute(terug, s.r, s.i, &u.r, &u.i); return vDSP.multiply(1 / Float(Self.n), u.r) }

    /// Evenveel terug als erin gaat, in hele blokken; de rest wacht op de volgende keer.
    public func neem(mic: [Float], anderen: [Float]) -> [Float] {
        rijM += mic; rijX += anderen; var uit: [Float] = [], p = 0
        while rijX.count - p >= Self.blok { uit += doe(Array(rijM[p..<p + Self.blok]), Array(rijX[p..<p + Self.blok])); p += Self.blok }
        rijM.removeFirst(p); rijX.removeFirst(p); return uit
    }

    private func doe(_ d: [Float], _ ref: [Float]) -> [Float] {
        let n = Self.n, b = Self.blok, nul = [Float](repeating: 0, count: b)
        x.removeLast(); x.insert(fft(vorigeX + ref), at: 0); vorigeX = ref
        // Wat de kamer van het computergeluid maakt.
        var s = Spectrum()
        for k in 0..<Self.delen { for j in 0..<n { s.r[j] += w[k].r[j] * x[k].r[j] - w[k].i[j] * x[k].i[j]; s.i[j] += w[k].r[j] * x[k].i[j] + w[k].i[j] * x[k].r[j] } }
        let y = Array(ifft(s)[b...]), e = vDSP.subtract(d, y), ee = fft(nul + e)
        for j in 0..<n { stem[j] = 0.8 * stem[j] + 0.2 * (ee.r[j] * ee.r[j] + ee.i[j] * ee.i[j]) }
        var rest = [Float](repeating: 0, count: n)
        for k in 0..<Self.delen { for j in 0..<n { rest[j] += onzeker[k][j] * (x[k].r[j] * x[k].r[j] + x[k].i[j] * x[k].i[j]) } }
        let a2: Float = 0.9992
        for k in 0..<Self.delen {
            var g = Spectrum()
            for j in 0..<n {
                let m = onzeker[k][j] / (0.5 * rest[j] + stem[j] + 1e-6), xr = x[k].r[j], xi = x[k].i[j]
                g.r[j] = m * (xr * ee.r[j] + xi * ee.i[j]); g.i[j] = m * (xr * ee.i[j] - xi * ee.r[j])
                onzeker[k][j] = max(1e-7, a2 * (1 - 0.5 * m * (xr * xr + xi * xi)) * onzeker[k][j] + (1 - a2) * (w[k].r[j] * w[k].r[j] + w[k].i[j] * w[k].i[j]))
            }
            var t = ifft(g); for j in b..<n { t[j] = 0 }
            let c = fft(t); w[k].r = vDSP.add(w[k].r, c.r); w[k].i = vDSP.add(w[k].i, c.i)
        }
        // Wat er nog doorheen komt (kleine luidsprekers vervormen) per toonhoogte zachter zetten.
        let se = fft(vDSP.multiply(venster, vorigeE + e)), sy = fft(vDSP.multiply(venster, vorigeY + y)); vorigeE = e; vorigeY = y
        var u = Spectrum(), teller: Float = 0, noemer: Float = 1e-9
        for j in 0..<n {
            let qe = se.r[j] * se.r[j] + se.i[j] * se.i[j], qy = sy.r[j] * sy.r[j] + sy.i[j] * sy.i[j]
            // Beweegt de rest mee met de echo, dan is het echo; zo niet, dan is het je stem.
            let de = qe - pe[j], dy = qy - py[j]; teller += de * dy; noemer += dy * dy
            pe[j] = 0.7 * pe[j] + 0.3 * qe; py[j] = 0.7 * py[j] + 0.3 * qy
        }
        if noemer > 1e-3 { lek = max(0.01, min(0.5, 0.98 * lek + 0.02 * max(0, teller / noemer))) }
        for j in 0..<n {
            let echo = 3 * lek * py[j] + 0.25 * rest[j], doel = max(0.03, 1 - echo / (pe[j] + 1e-9))
            gain[j] = doel < gain[j] ? 0.3 * gain[j] + 0.7 * doel : 0.6 * gain[j] + 0.4 * doel
            u.r[j] = se.r[j] * gain[j]; u.i[j] = se.i[j] * gain[j]
        }
        let t = vDSP.multiply(venster, ifft(u)), klaar = vDSP.add(staart, Array(t[..<b])); staart = Array(t[b...])
        return klaar
    }
}

/// Het stemfilter van macOS zelf: laat stemmen door en dempt ventilator, toetsenbord en geroezemoes. Draait op de Mac.
public final class Stemfilter {
    private let u: AUAudioUnit, mix: AUParameter?, f: AVAudioFormat, binnen: AVAudioPCMBuffer, buiten: AVAudioPCMBuffer
    private var t = 0.0, rij: [Float] = []
    private static let blok = 256
    public let achter: Int
    public var sterkte: Float { get { mix?.value ?? 0 } set { mix?.value = newValue } }
    public init(hz: Double, sterkte s: Float) throws {
        f = AVAudioFormat(standardFormatWithSampleRate: hz, channels: 1)!
        u = try AUAudioUnit(componentDescription: .init(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        try u.inputBusses[0].setFormat(f); try u.outputBusses[0].setFormat(f); u.inputBusses[0].isEnabled = true; u.outputBusses[0].isEnabled = true; u.maximumFramesToRender = AUAudioFrameCount(Self.blok)
        let unit = u
        func p(_ id: AudioUnitParameterID) -> AUParameter? { unit.parameterTree?.allParameters.first { $0.address == UInt64(id) } }
        p(AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate))?.value = Float(kAUSoundIsolationSoundType_Voice); mix = p(AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent)); mix?.value = s
        try u.allocateRenderResources(); achter = Int((u.latency * hz).rounded())
        binnen = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(Self.blok))!; buiten = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(Self.blok))!
    }
    public func neem(_ x: [Float]) throws -> [Float] {
        rij += x; var uit: [Float] = [], p = 0; let k = Self.blok, r = u.renderBlock, van = binnen.floatChannelData![0]
        while rij.count - p >= k {
            for i in 0..<k { van[i] = rij[p + i] }; p += k
            buiten.frameLength = AVAudioFrameCount(k); var vl = AudioUnitRenderActionFlags(), ts = AudioTimeStamp(); ts.mFlags = .sampleTimeValid; ts.mSampleTime = t; t += Double(k)
            let s = r(&vl, &ts, AUAudioFrameCount(k), 0, buiten.mutableAudioBufferList) { _, _, m, _, l in
                let b = UnsafeMutableAudioBufferListPointer(l)
                if let d = b[0].mData { memcpy(d, van, Int(m) * 4) } else { b[0].mData = UnsafeMutableRawPointer(van) }
                b[0].mDataByteSize = m * 4; return noErr
            }
            guard s == noErr, let d = UnsafeMutableAudioBufferListPointer(buiten.mutableAudioBufferList)[0].mData?.assumingMemoryBound(to: Float.self) else { throw Fout("Het stemfilter stopte (\(s)).") }
            uit += UnsafeBufferPointer(start: d, count: k)
        }
        rij.removeFirst(p); return uit
    }
}

/// Maakt de opname schoon voordat ze wordt opgeslagen: eerst de echo eruit, dan de ruis. Beide kanten blijven gelijk lopen.
public final class Schoonmaak {
    public struct Keuze: Equatable, Sendable {
        public var echo = true, ruis = true, ruisAnderen = false
        public init(echo: Bool = true, ruis: Bool = true, ruisAnderen: Bool = false) { self.echo = echo; self.ruis = ruis; self.ruisAnderen = ruisAnderen }
    }
    public static let maat = Opnamebestand.maat
    /// Harder filteren klinkt nog stiller, maar kost woorden in het transcript (gemeten: 1,9% fout bij 75, 5% bij 100).
    public static let opname: Float = 75
    private let sterkte: Float
    public var keuze: Keuze { didSet { stel() } }
    private let echo = Echo(), ik: Stemfilter?, zij: Stemfilter?
    private var omM: AVAudioConverter?, omX: AVAudioConverter?, omMaat = 0.0, rauw: [Float], refs: [Float], klaarM: [Float] = [], klaarX: [Float] = []
    public init(_ k: Keuze, sterkte s: Float = Schoonmaak.opname) {
        sterkte = s; keuze = k; ik = try? Stemfilter(hz: Self.maat, sterkte: 0); zij = try? Stemfilter(hz: Self.maat, sterkte: 0)
        rauw = .init(repeating: 0, count: Echo.achter); refs = rauw; stel()
    }
    private func stel() { ik?.sterkte = keuze.ruis ? sterkte : 0; zij?.sterkte = keuze.ruisAnderen ? sterkte : 0 }
    /// Of het stemfilter van macOS op deze Mac te gebruiken is.
    public var metFilter: Bool { ik != nil }
    /// Zoveel loopt de schone opname achter.
    public var achter: Double { Double(Echo.achter + (ik?.achter ?? 0)) / Self.maat }

    public func neem(mic: [Float], anderen: [Float], hz: Double) throws -> (mic: [Float], anderen: [Float]) {
        if hz != Self.maat, omM == nil || omMaat != hz { omM = Self.omzetter(hz); omX = Self.omzetter(hz); omMaat = hz }
        let m = hz == Self.maat ? mic : try Self.om(mic, omM!, hz), x = hz == Self.maat ? anderen : try Self.om(anderen, omX!, hz), k = min(m.count, x.count)
        let a = echo.neem(mic: Array(m[..<k]), anderen: Array(x[..<k]))
        rauw += m[..<k]; refs += x[..<k]
        let z = keuze.echo ? a : Array(rauw[..<a.count]), y = Array(refs[..<a.count]); rauw.removeFirst(a.count); refs.removeFirst(a.count)
        klaarM += try ik?.neem(z) ?? z; klaarX += try zij?.neem(y) ?? y
        let n = min(klaarM.count, klaarX.count); defer { klaarM.removeFirst(n); klaarX.removeFirst(n) }
        return (Array(klaarM[..<n]), Array(klaarX[..<n]))
    }
    /// Wat er nog in de filters zit.
    public func rest() throws -> (mic: [Float], anderen: [Float]) { let z = [Float](repeating: 0, count: Int(achter * Self.maat) + 512); return try neem(mic: z, anderen: z, hz: Self.maat) }

    private static func omzetter(_ hz: Double) -> AVAudioConverter? { AVAudioConverter(from: AVAudioFormat(standardFormatWithSampleRate: hz, channels: 1)!, to: AVAudioFormat(standardFormatWithSampleRate: maat, channels: 1)!) }
    static func om(_ x: [Float], _ c: AVAudioConverter, _ hz: Double) throws -> [Float] {
        guard !x.isEmpty else { return [] }
        let b = AVAudioPCMBuffer(pcmFormat: c.inputFormat, frameCapacity: AVAudioFrameCount(x.count))!; b.frameLength = b.frameCapacity; x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        let u = AVAudioPCMBuffer(pcmFormat: c.outputFormat, frameCapacity: AVAudioFrameCount(Double(x.count) * c.outputFormat.sampleRate / hz) + 64)!; var op = false, fout: NSError?
        c.convert(to: u, error: &fout) { _, s in if op { s.pointee = .noDataNow; return nil }; op = true; s.pointee = .haveData; return b }
        if let fout { throw fout }
        return Array(UnsafeBufferPointer(start: u.floatChannelData![0], count: Int(u.frameLength)))
    }
}

/// Van de schone opname (24 kHz) naar de schijnmicrofoon (48 kHz). De twee hebben elk hun eigen klok; een onhoorbaar kleine snelheidsaanpassing houdt ze bij elkaar.
public final class Doorgeef: @unchecked Sendable {
    public static let uit = 48_000.0
    /// Zoveel geluid ligt er klaar: genoeg om een hapering op te vangen, kort genoeg om vlot te praten.
    static let doel = 1440.0, meest = 9600
    private let slot = NSLock(), c: AVAudioConverter
    private var rij: [Float] = [], plek = 1.0, loopt = false, vulling = Doorgeef.doel
    public init() { c = AVAudioConverter(from: AVAudioFormat(standardFormatWithSampleRate: Schoonmaak.maat, channels: 1)!, to: AVAudioFormat(standardFormatWithSampleRate: Self.uit, channels: 1)!)! }
    public func geef(_ x: [Float]) {
        guard let y = try? Schoonmaak.om(x, c, Schoonmaak.maat) else { return }
        slot.withLock { rij += y; if rij.count > Self.meest { let k = rij.count - Int(Self.doel) - 4; rij.removeFirst(k); plek = 1 } } // te ver achter geraakt: liever een hapje kwijt dan blijvende vertraging
    }
    public func neem(_ p: UnsafeMutablePointer<Float>, _ n: Int) {
        slot.lock(); defer { slot.unlock() }
        if !loopt { if Double(rij.count) < Self.doel + Double(n) { p.update(repeating: 0, count: n); return }; loopt = true; plek = 1; vulling = Self.doel }
        vulling = 0.98 * vulling + 0.02 * (Double(rij.count) - plek - Double(n))
        let stap = 1 + max(-0.003, min(0.003, (vulling - Self.doel) / Self.doel * 0.004))
        for i in 0..<n {
            let k = Int(plek); if k + 2 >= rij.count { (p + i).update(repeating: 0, count: n - i); loopt = false; break }
            let t = Float(plek - Double(k)), a = rij[k - 1], b = rij[k], d = rij[k + 1], e = rij[k + 2]
            p[i] = b + 0.5 * t * (d - a + t * (2 * a - 5 * b + 4 * d - e + t * (3 * (b - d) + e - a))); plek += stap
        }
        let weg = min(rij.count, max(0, Int(plek) - 1)); rij.removeFirst(weg); plek -= Double(weg)
    }
    var klaarLiggend: Int { slot.withLock { rij.count } }
}
