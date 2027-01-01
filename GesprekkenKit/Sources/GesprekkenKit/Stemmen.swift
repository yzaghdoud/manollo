import Foundation
import CoreML
import AudioToolbox

/// Leest versleutelde audio als 16 kHz mono, rechtstreeks uit het geheugen. Er komt niets onversleuteld op schijf.
public final class Geluid {
    public static let maat = 16_000.0
    private final class Bron { let l: AudioLezer; init(_ l: AudioLezer) { self.l = l } }
    private let bron: Bron
    private var bestand: AudioFileID?, ext: ExtAudioFileRef?
    private let hz: Double, kanalen: Int
    public private(set) var duur = 0.0

    public init(_ l: AudioLezer, uti: String?) throws {
        bron = Bron(l)
        let soort: AudioFileTypeID = ["public.mp3": kAudioFileMP3Type, "com.apple.m4a-audio": kAudioFileM4AType, "public.mpeg-4": kAudioFileMPEG4Type, "com.microsoft.waveform-audio": kAudioFileWAVEType, AudioSoort.opname: kAudioFileAAC_ADTSType][uti ?? ""] ?? 0
        var s = AudioFileOpenWithCallbacks(Unmanaged.passUnretained(bron).toOpaque(), { p, van, n, naar, uit in
            guard let d = try? Unmanaged<Bron>.fromOpaque(p).takeUnretainedValue().l.lees(vanaf: Int(van), aantal: Int(n)) else { uit.pointee = 0; return kAudioFileUnspecifiedError }
            d.copyBytes(to: naar.assumingMemoryBound(to: UInt8.self), count: d.count); uit.pointee = UInt32(d.count); return noErr
        }, nil, { Int64(Unmanaged<Bron>.fromOpaque($0).takeUnretainedValue().l.lengte) }, nil, soort, &bestand)
        if s == noErr { s = ExtAudioFileWrapAudioFileID(bestand!, false, &ext) }
        var eigen = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if s == noErr { s = ExtAudioFileGetProperty(ext!, kExtAudioFileProperty_FileDataFormat, &n, &eigen) }
        hz = eigen.mSampleRate
        // Zelf mengen: macOS pakt van twee kanalen alleen het linker.
        kanalen = max(1, Int(eigen.mChannelsPerFrame)); let k = UInt32(kanalen)
        var f = AudioStreamBasicDescription(mSampleRate: Self.maat, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4 * k, mFramesPerPacket: 1, mBytesPerFrame: 4 * k, mChannelsPerFrame: k, mBitsPerChannel: 32, mReserved: 0)
        if s == noErr { s = ExtAudioFileSetProperty(ext!, kExtAudioFileProperty_ClientDataFormat, n, &f) }
        guard s == noErr, hz > 0 else { sluit(); throw Fout("Deze audio kan niet worden gelezen (\(s)).") }
        var l = Int64(0); n = 8
        if ExtAudioFileGetProperty(ext!, kExtAudioFileProperty_FileLengthFrames, &n, &l) == noErr { duur = Double(l) / hz }
    }
    deinit { sluit() }
    private func sluit() { if let e = ext { ExtAudioFileDispose(e); ext = nil }; if let b = bestand { AudioFileClose(b); bestand = nil } }

    public func lees(vanaf: Double, duur: Double) throws -> [Float] {
        guard let ext, ExtAudioFileSeek(ext, Int64(max(0, vanaf) * hz)) == noErr else { throw Fout("Spoelen in de audio lukt niet.") }
        var uit = [Float](repeating: 0, count: max(0, Int(duur * Self.maat))), vol = 0
        let k = kanalen
        var stuk = [Float](repeating: 0, count: 32_768 * k)
        while vol < uit.count {
            var n = UInt32(min(uit.count - vol, 32_768))
            let s = stuk.withUnsafeMutableBytes { b -> OSStatus in
                var l = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: UInt32(k), mDataByteSize: n * 4 * UInt32(k), mData: b.baseAddress!))
                return ExtAudioFileRead(ext, &n, &l)
            }
            guard s == noErr else { throw Fout("De audio kan niet worden gelezen (\(s)).") }
            if n == 0 { break }
            if k == 1 { uit.replaceSubrange(vol..<vol + Int(n), with: stuk[0..<Int(n)]) }
            else { for i in 0..<Int(n) { var x: Float = 0; for j in 0..<k { x += stuk[i * k + j] }; uit[vol + i] = x / Float(k) } }
            vol += Int(n)
        }
        return Array(uit.prefix(vol))
    }
}

/// Maakt van spraak een stemafdruk: 256 getallen die bij dezelfde stem op elkaar lijken. Alles op deze Mac.
public final class Stemherkenner: @unchecked Sendable {
    /// Afdrukken van verschillende modellen zijn niet te vergelijken.
    public static let model = "wespeaker-community1-1"
    static let venster = 160_000
    private let fbank: MLModel, stem: MLModel

    public init(map: URL) throws {
        let c = MLModelConfiguration(); c.computeUnits = .cpuOnly
        let e = MLModelConfiguration(); e.computeUnits = .all
        fbank = try MLModel(contentsOf: map.appendingPathComponent("FBank.mlmodelc"), configuration: c)
        stem = try MLModel(contentsOf: map.appendingPathComponent("Embedding.mlmodelc"), configuration: e)
    }

    /// Eén stuk spraak van hooguit tien seconden.
    public func afdruk(_ m: [Float]) throws -> [Float]? {
        guard m.count >= 24_000 else { return nil }
        let n = min(m.count, Self.venster)
        let a = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.venster)], dataType: .float32)
        // Te kort? Herhalen in plaats van stilte, want stilte verschuift het gemiddelde.
        a.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in for i in 0..<Self.venster { p[i] = m[i % n] } }
        // Pauzes tellen niet mee.
        let w = try MLMultiArray(shape: [1, 589], dataType: .float32), stap = Self.venster / 589
        var luid = [Float](repeating: 0, count: 589)
        a.withUnsafeBufferPointer(ofType: Float.self) { p in for i in 0..<589 { var s: Float = 0; for k in i * stap..<(i + 1) * stap { s += p[k] * p[k] }; luid[i] = s / Float(stap) } }
        let grens = max(1e-9, luid.sorted()[530] * 0.001)
        guard luid.filter({ $0 > grens }).count > 90 else { return nil }
        w.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in for i in 0..<589 { p[i] = luid[i] > grens ? 1 : 0 } }
        guard let f = try fbank.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": a])).featureValue(for: "fbank_features")?.multiArrayValue,
              let e = try stem.prediction(from: MLDictionaryFeatureProvider(dictionary: ["fbank_features": f, "weights": w])).featureValue(for: "embedding")?.multiArrayValue else { throw Fout("Het stemmodel gaf geen antwoord.") }
        return Vector.een((0..<e.count).map { e[$0].floatValue })
    }

    /// Het gemiddelde van meerdere stukken. Een stuk dat er duidelijk niet bij hoort (iemand anders erdoorheen) telt niet mee.
    public static func samen(_ v: [[Float]]) -> [Float]? {
        guard let m = Vector.gemiddeld(v) else { return nil }
        let goed = v.filter { Vector.gelijk($0, m) > 0.4 }
        return goed.count >= max(1, v.count / 2) ? Vector.gemiddeld(goed) : nil
    }
}

public enum Vector {
    public static func een(_ v: [Float]) -> [Float]? { let l = v.reduce(0) { $0 + $1 * $1 }.squareRoot(); return l.isFinite && l > 1e-6 ? v.map { $0 / l } : nil }
    public static func gelijk(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
    public static func gemiddeld(_ v: [[Float]]) -> [Float]? {
        guard var s = v.first else { return nil }
        for x in v.dropFirst() { for i in s.indices { s[i] += x[i] } }
        return een(s)
    }
}

/// Een naam die de app voorstelt omdat de stem lijkt op die uit een ander gesprek.
public struct Stemvoorstel: Hashable, Sendable {
    public let naam: String
    public let gelijkenis: Float
    /// Sterk genoeg om in één keer over te nemen. Anders is het alleen een vermoeden.
    public let zeker: Bool
    /// In hoeveel gesprekken deze naam al bekend is.
    public let gesprekken: Int
}

public struct BekendeStem: Sendable {
    public let naam: String, vector: [Float], gesprekken: Int
    public init(naam: String, vector: [Float], gesprekken: Int) { self.naam = naam; self.vector = vector; self.gesprekken = gesprekken }
}

public enum Stemkeuze {
    // Gemeten met proef/stemmeet; zie ook PLAN-gesprekken.md.
    static let zeker: Float = 0.62, misschien: Float = 0.56, afstand: Float = 0.08

    public static func voorstel(_ v: [Float], _ bekend: [BekendeStem], niet: Set<String> = []) -> Stemvoorstel? {
        let r = bekend.filter { !niet.contains($0.naam.lowercased()) }.map { ($0, Vector.gelijk(v, $0.vector)) }.sorted { $0.1 > $1.1 }
        guard let top = r.first, top.1 >= misschien else { return nil }
        // Twee schrijfwijzen van één naam klinken hetzelfde: dan telt de naam die het vaakst voorkomt.
        let zelfde = r.filter { $0.1 >= misschien && Vector.gelijk($0.0.vector, top.0.vector) >= 0.7 }
        let beste = zelfde.max { $0.0.gesprekken < $1.0.gesprekken } ?? top
        let volgende = r.first { x in !zelfde.contains { $0.0.naam == x.0.naam } }?.1 ?? -1
        guard top.1 - volgende >= afstand / 2 else { return nil }
        return Stemvoorstel(naam: beste.0.naam, gelijkenis: top.1, zeker: top.1 >= zeker && top.1 - volgende >= afstand, gesprekken: beste.0.gesprekken)
    }

    /// Welke stukken van de opname bij een spreker horen: de langste beurten, zonder de randen waar mensen door elkaar praten.
    static func stukken(_ beurten: [(start: Double, eind: Double)], meeste: Int = 12) -> [(start: Double, duur: Double)] {
        var uit: [(start: Double, duur: Double)] = []
        for b in beurten {
            var s = b.start + 0.4; let e = b.eind - 0.6
            while e - s >= 3 { let d = min(10, e - s); uit.append((s, d)); s += 10 }
        }
        return Array(uit.sorted { $0.duur == $1.duur ? $0.start < $1.start : $0.duur > $1.duur }.prefix(meeste))
    }
}

extension Archief {
    public var stemmenAan: Bool { ((try? db.rijen("SELECT waarde FROM instelling WHERE sleutel = 'stemmen'").first?.int("waarde")) ?? nil) != 0 }
    /// Uitzetten wist alle stemafdrukken. De namen die je gaf blijven.
    public func zetStemmen(_ aan: Bool) throws {
        try db.transactie {
            try db.uitvoeren("INSERT INTO instelling (sleutel, waarde) VALUES ('stemmen', ?) ON CONFLICT (sleutel) DO UPDATE SET waarde = excluded.waarde", [.int(aan ? 1 : 0)])
            if !aan { try db.uitvoeren("DELETE FROM stem") }
        }
    }

    /// Gesprekken met audio waarvan nog niet van elke spreker is geluisterd.
    public func zonderStem() throws -> [String] {
        guard stemmenAan else { return [] }
        return try db.rijen("""
            SELECT g.id FROM gesprek g WHERE g.verwijderd IS NULL AND audio_bestand IS NOT NULL AND EXISTS (SELECT 1 FROM spreker s WHERE s.gesprek = g.id
              AND NOT EXISTS (SELECT 1 FROM stem t WHERE t.spreker = s.id AND t.model = ?) AND EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = g.id AND a.spreker = s.id))
            ORDER BY start DESC
            """, [.tekst(Stemherkenner.model)]).map { $0.tekst("id") }
    }

    /// Luistert een gesprek af en bewaart van elke spreker een stemafdruk. `gestopt` wordt na elk stuk gevraagd.
    public func luister(_ id: String, _ h: Stemherkenner, gestopt: () -> Bool = { false }) throws {
        let klaar = Set(try db.rijen("SELECT spreker FROM stem WHERE model = ?", [.tekst(Stemherkenner.model)]).map { $0.int("spreker") })
        let r = try db.rijen("SELECT start, spreker FROM alinea WHERE gesprek = ? ORDER BY volgorde", [.tekst(id)])
        let duur = try db.rijen("SELECT duur FROM gesprek WHERE id = ?", [.tekst(id)]).first?.real("duur") ?? 0
        var beurten: [Int: [(start: Double, eind: Double)]] = [:], n = 0
        while n < r.count {
            var e = n + 1; while e < r.count, r[e].intOfNil("spreker") == r[n].intOfNil("spreker") { e += 1 }
            // Na de laatste beurt loopt de opname vaak nog even leeg door.
            if let s = r[n].intOfNil("spreker") { beurten[s, default: []].append((r[n].real("start"), e < r.count ? r[e].real("start") : min(duur, r[e - 1].real("start") + 15))) }
            n = e
        }
        let doen = beurten.filter { !klaar.contains($0.key) }.sorted { $0.key < $1.key }
        guard !doen.isEmpty, let a = try audio(id) else { return }
        // Onleesbare audio: leeg bewaren, anders probeert de app het eindeloos opnieuw.
        let geluid = try? Geluid(a.lezer, uti: a.uti)
        for (s, b) in doen {
            var v: [[Float]] = [], sec = 0.0
            for p in Stemkeuze.stukken(b) where geluid != nil {
                if gestopt() { return }
                if let m = try? geluid!.lees(vanaf: p.start, duur: p.duur), let x = try h.afdruk(m) { v.append(x); sec += p.duur }
            }
            let uit = sec >= 6 ? Stemherkenner.samen(v) : nil
            if gestopt() { return }
            try db.uitvoeren("INSERT OR REPLACE INTO stem (spreker, vector, seconden, model) SELECT id, ?, ?, ? FROM spreker WHERE id = ?",
                [uit.map { .blob($0.withUnsafeBytes { Data($0) }) } ?? .null, .real(sec), .tekst(Stemherkenner.model), .int(Int64(s))])
        }
    }

    /// Voor elke spreker zonder naam: wie het volgens de stem is.
    public func stemvoorstellen() throws -> [Int: Stemvoorstel] {
        guard stemmenAan else { return [:] }
        let r = try db.rijen("SELECT s.id, s.gesprek, s.naam, t.vector, t.seconden FROM stem t JOIN spreker s ON s.id = t.spreker WHERE t.vector IS NOT NULL AND t.model = ?", [.tekst(Stemherkenner.model)])
        func vector(_ x: Rij) -> [Float] { x.blob("vector").map { d in d.withUnsafeBytes { b in (0..<d.count / 4).map { b.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } } } ?? [] }
        var groep: [String: [Rij]] = [:], onbekend: [Rij] = []
        for x in r { if Namen.nummer(x.tekst("naam")) == nil { groep[x.tekst("naam").lowercased(), default: []].append(x) } else { onbekend.append(x) } }
        let bekend = groep.values.compactMap { g -> BekendeStem? in
            // Wie langer aan het woord was telt zwaarder, tot een minuut.
            Vector.gemiddeld(g.map { x in let w = Float(min(60, x.real("seconden"))); return vector(x).map { $0 * w } }).map { BekendeStem(naam: g[0].tekst("naam"), vector: $0, gesprekken: Set(g.map { $0.tekst("gesprek") }).count) }
        }
        var niet: [Int: Set<String>] = [:]
        for x in try db.rijen("SELECT spreker, naam FROM stem_nee") { niet[x.int("spreker"), default: []].insert(x.tekst("naam")) }
        var uit: [Int: Stemvoorstel] = [:], eerste: [String: Int] = [:]
        // Wie al meedoet, is daar volgens Krisp een ander. Dan blijft het een vermoeden: overnemen zou twee mensen samenvoegen.
        let erbij = Set(try db.rijen("SELECT gesprek, naam FROM spreker s WHERE EXISTS (SELECT 1 FROM alinea a WHERE a.gesprek = s.gesprek AND a.spreker = s.id)").map { $0.tekst("gesprek") + "\u{1f}" + $0.tekst("naam").lowercased() })
        for x in onbekend {
            guard var v = Stemkeuze.voorstel(vector(x), bekend, niet: niet[x.int("id")] ?? []) else { continue }
            if erbij.contains(x.tekst("gesprek") + "\u{1f}" + v.naam.lowercased()) { v = .init(naam: v.naam, gelijkenis: v.gelijkenis, zeker: false, gesprekken: v.gesprekken) }
            uit[x.int("id")] = v
            // Lijken er in één gesprek twee op dezelfde persoon, dan is alleen de beste zeker.
            let k = x.tekst("gesprek") + "\u{1f}" + v.naam
            if let e = eerste[k] { let min = uit[e]!.gelijkenis < v.gelijkenis ? e : x.int("id"); let m = uit[min]!; uit[min] = .init(naam: m.naam, gelijkenis: m.gelijkenis, zeker: false, gesprekken: m.gesprekken); if min == e { eerste[k] = x.int("id") } }
            else { eerste[k] = x.int("id") }
        }
        return uit
    }
    public func nietDeStemVan(_ spreker: Int, _ naam: String) throws { try db.uitvoeren("INSERT OR IGNORE INTO stem_nee (spreker, naam) VALUES (?, ?)", [.int(Int64(spreker)), .tekst(naam.lowercased())]) }
    /// Aantal bewaarde afdrukken, voor de controle.
    public func aantalStemmen() throws -> Int { try db.rijen("SELECT count(vector) AS n FROM stem").first?.int("n") ?? 0 }
}
