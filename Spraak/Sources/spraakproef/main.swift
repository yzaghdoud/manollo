import Foundation
import AVFoundation
import Spraak

// spraakproef <map met modellen> <geluid> [model-id] [tekstbestand met wat er gezegd is]
// In een functie, zodat de modellen zijn vrijgegeven voordat het programma stopt.
func draai() throws {
    let a = CommandLine.arguments, map = URL(fileURLWithPath: a[1])
    let f = try AVAudioFile(forReading: URL(fileURLWithPath: a[2]), commonFormat: .pcmFormatFloat32, interleaved: false)
    precondition(f.processingFormat.sampleRate == 16000 && f.processingFormat.channelCount == 1, "16 kHz mono graag")
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!; try f.read(into: b)
    let m = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), duur = Double(m.count) / 16000
    func klok<T>(_ n: String, _ f: () throws -> T) rethrows -> T { let t = Date(); let r = try f(); print("\(n): \(String(format: "%.1f", Date().timeIntervalSince(t))) s"); return r }
    print("duur \(Int(duur)) s")
    let d = try klok("sprekersmodel laden") { try Sprekerscheider(map.appendingPathComponent(Spraakmodel.sprekers)) }
    let wie = try klok("sprekers scheiden") { try d.beurten(m) }
    print("sprekers: \(Set(wie.map(\.spreker)).count), beurten: \(wie.count)")
    for x in Spraakmodel.alle where a.count < 4 || a[3] == "alle" || a[3] == x.id {
        print("== \(x.naam)")
        let u = try klok("laden") { try Uitschrijver(map.appendingPathComponent(x.bestand)) }
        let w = try klok("uitschrijven") { try u.woorden(m, beurten: wie) }
        let s = Knippen.stukken(w, wie)
        print("woorden: \(w.count), alinea's: \(s.count)")
        if a.count > 4 { print("fout: \(String(format: "%.1f", Verschil.deel(try String(contentsOfFile: a[4], encoding: .utf8), s.map(\.tekst).joined(separator: " ")) * 100))%") }
        if ProcessInfo.processInfo.environment["TOON"] != nil { for y in s { print(String(format: "[%.1f] S%d  ", y.start, y.spreker) + y.tekst) } }
    }
}
try draai()
