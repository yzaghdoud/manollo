import Foundation
import TranscribeCpp

public struct Spraakmodel: Identifiable, Hashable, Sendable {
    public let id: String, naam: String, bestand: String
    /// Dit model mist tekst als er in één stuk van spreker wordt gewisseld.
    var perBeurt = false
    public static let alle = [
        Spraakmodel(id: "cohere-transcribe-2.0", naam: "Cohere Transcribe 2", bestand: "cohere-transcribe-2.0-Q8_0.gguf"),
        Spraakmodel(id: "gigaam-multilingual-v2", naam: "GigaAM Multilingual", bestand: "gigaam-multilingual-v2-e2e-rnnt-Q8_0.gguf", perBeurt: true),
        Spraakmodel(id: "whisper-large-v3", naam: "Whisper large v3", bestand: "whisper-large-v3-Q8_0.gguf"),
    ]
    public static let sprekers = "Nemotron-3-Diarization-Q8_0.gguf"
}

public struct Woord: Hashable, Sendable {
    public var start: Double, eind: Double, tekst: String
    public init(_ start: Double, _ eind: Double, _ tekst: String) { self.start = start; self.eind = eind; self.tekst = tekst }
}
/// Iemand aan het woord. Beurten van verschillende sprekers kunnen overlappen.
public struct Beurt: Hashable, Sendable {
    public var start: Double, eind: Double, spreker: Int
    public init(_ start: Double, _ eind: Double, _ spreker: Int) { self.start = start; self.eind = eind; self.spreker = spreker }
}
public struct Stuk: Hashable, Sendable, Codable {
    /// 1 is wie het eerst sprak; 0 als het niet duidelijk is.
    public var start: Double, eind: Double, spreker: Int, tekst: String
    /// Het begin van elk woord in `tekst`.
    public var tijden: [Double]
    public init(_ start: Double, _ eind: Double, _ spreker: Int, _ tekst: String, tijden: [Double] = []) { self.start = start; self.eind = eind; self.spreker = spreker; self.tekst = tekst; self.tijden = tijden }
}

public struct Spraakfout: LocalizedError { public let errorDescription: String?; init(_ s: String) { errorDescription = s } }

/// Wie wanneer spreekt, tot acht stemmen.
public final class Sprekerscheider: @unchecked Sendable {
    private let s: DiarizeSession, stop = CancellationToken()
    public init(_ u: URL) throws {
        Transcribe.disableLogging(); try Transcribe.ensureCompatible()
        s = try TranscribeCpp.Model(path: u.path).diarizeSession(); s.setCancellationToken(stop)
    }
    public func annuleer() { stop.cancel() }
    /// 16 kHz mono.
    public func beurten(_ m: [Float]) throws -> [Beurt] {
        guard m.count > 1600 else { return [] }
        return try s.run(m).map { Beurt(Double($0.t0Ms) / 1000, Double($0.t1Ms) / 1000, Int($0.speakerId)) }.sorted { $0.start < $1.start }
    }
}

public final class Uitschrijver: @unchecked Sendable {
    static let maat = 16_000
    private let s: Session, stop = CancellationToken(), perBeurt: Bool
    public init(_ u: URL) throws {
        Transcribe.disableLogging(); try Transcribe.ensureCompatible()
        perBeurt = Spraakmodel.alle.first { $0.bestand == u.lastPathComponent }?.perBeurt ?? false
        guard FileManager.default.fileExists(atPath: u.path) else { throw Spraakfout("Het spraakmodel \(u.lastPathComponent) ontbreekt in de app.") }
        s = try Modelkast.haal(u).session(); s.setCancellationToken(stop)
    }
    public func annuleer() { stop.cancel() }

    /// Alleen de tekst van een kort stuk, zonder tijden. Dat is het snelst.
    public func tekst(_ m: [Float], taal: String? = "nl") throws -> String {
        guard m.count >= 1600 else { return "" }
        do { return try s.run(m, options: RunOptions(timestamps: .none, language: taal)).text.trimmingCharacters(in: .whitespacesAndNewlines) }
        catch { if stop.isCancelled { throw CancellationError() }; if let h = (error as? TranscribeError)?.partial?.text, !h.isEmpty { return h.trimmingCharacters(in: .whitespacesAndNewlines) }; throw Spraakfout("Het spraakmodel stopte: \(error)") }
    }

    /// Schrijft stuk voor stuk uit, geknipt in pauzes. Waar niemand praat wordt niets verzonnen, want dat slaan we over.
    public func woorden(_ m: [Float], beurten: [Beurt], taal: String? = "nl", voortgang: (Double) -> Void = { _ in }) throws -> [Woord] {
        var uit: [Woord] = []
        let duur = Double(m.count) / Double(Self.maat)
        for k in Knippen.blokken(beurten, duur: duur, perBeurt: perBeurt) {
            if stop.isCancelled { throw CancellationError() }
            let a = Int(k.start * Double(Self.maat)), b = min(m.count, Int(k.eind * Double(Self.maat)))
            if b - a >= 1600 {
                let t: Transcript; var gat = false
                do { t = try s.run(Array(m[a..<b]), options: RunOptions(timestamps: .auto, language: taal)) }
                catch {
                    if stop.isCancelled { throw CancellationError() }
                    guard let f = error as? TranscribeError, let half = f.partial else { throw Spraakfout("Het spraakmodel stopte op \(Int(k.start)) seconden: \(error)") }
                    t = half; gat = true
                }
                uit += Self.woorden(t, duur: k.eind - k.start).map { Woord($0.start + k.start, min(k.eind, $0.eind + k.start), $0.tekst) }
                // Het model kapte zichzelf af: zichtbaar laten, niet stil weglaten.
                if gat { uit.append(Woord(k.eind, k.eind, "[niet volledig]")) }
            }
            voortgang(min(1, k.eind / max(duur, 0.1)))
        }
        return uit
    }

    /// Het ene model geeft tijden per woord, het andere per lettergreep of per zin.
    static func woorden(_ t: Transcript, duur: Double) -> [Woord] {
        let w = t.words.flatMap { verdeel($0.text, Double($0.t0Ms) / 1000, Double($0.t1Ms) / 1000) }
        if !w.isEmpty { return w }
        let s = t.segments.flatMap { verdeel($0.text, Double($0.t0Ms) / 1000, Double($0.t1Ms) / 1000) }
        if !s.isEmpty { return s }
        let g = plak(t.tokens.map { ($0.text, Double($0.t0Ms) / 1000, Double($0.t1Ms) / 1000) }), tekst = t.text.split(whereSeparator: \.isWhitespace).map(String.init)
        // De tekst van het model is leidend; de tijden komen van de lettergrepen. Kloppen die niet samen, dan verdelen, maar nooit tekst weglaten.
        if g.count == tekst.count { return zip(g, tekst).map { Woord($0.start, $0.eind, $1) } }
        return verdeel(t.text, g.first?.start ?? 0, g.last?.eind ?? duur)
    }
    /// Lettergrepen tot woorden; "▁" of een spatie begint een nieuw woord.
    static func plak(_ t: [(String, Double, Double)]) -> [Woord] {
        var uit: [Woord] = [], nieuw = true
        for (x, a, b) in t {
            for (n, d) in x.replacingOccurrences(of: "▁", with: " ").split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                if n > 0 { nieuw = true }
                if d.isEmpty { continue }
                if nieuw || uit.isEmpty { uit.append(Woord(a, b, String(d))); nieuw = false } else { uit[uit.count - 1].tekst += d; uit[uit.count - 1].eind = b }
            }
        }
        return uit
    }
    /// Woorden naar lengte over de tijd van een zin verdelen.
    static func verdeel(_ tekst: String, _ van: Double, _ tot: Double) -> [Woord] {
        let w = tekst.split(whereSeparator: \.isWhitespace).map(String.init), n = Double(w.reduce(0) { $0 + $1.count + 1 })
        var p = van
        return w.map { x in let e = p + (tot - van) * Double(x.count + 1) / max(n, 1); defer { p = e }; return Woord(p, e, x) }
    }
}
