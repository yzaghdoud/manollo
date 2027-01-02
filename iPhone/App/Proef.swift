#if DEBUG
import AVFoundation
import Inleveren

/// Alleen voor de simulator: koppelen zonder camera en geluid uit een bestand in plaats van de microfoon.
@MainActor enum Proef {
    nonisolated(unsafe) static var geluid: URL?, echt = false, nieuweCode: String?
    static func start(_ v: Voorraad) {
        let a = CommandLine.arguments; func w(_ n: String) -> String? { a.firstIndex(of: n).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let k = w("-koppel").flatMap(Koppelcode.init) { v.koppel(k) }
        nieuweCode = w("-scan")
        geluid = w("-proefgeluid").map { URL(filePath: $0) }; echt = a.contains("-echt")
        // Siri of een wekker midden in de opname.
        if a.contains("-onderbreek") {
            func stuur(_ t: AVAudioSession.InterruptionType, _ o: AVAudioSession.InterruptionOptions) { NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: t.rawValue, AVAudioSessionInterruptionOptionKey: o.rawValue]) }
            Task { try? await Task.sleep(for: .seconds(6)); stuur(.began, []); try? await Task.sleep(for: .seconds(5)); stuur(.ended, .shouldResume); try? await Task.sleep(for: .seconds(5)); stuur(.began, []); try? await Task.sleep(for: .seconds(2)); stuur(.ended, []) }
        }
        // Wat er in het deelvenster zou komen, om op de Mac te bekijken.
        if let m = w("-pakin") { for (i, u) in ((try? Voorraad.pakIn(v.stukken)) ?? []).enumerated() { try? FileManager.default.copyItem(at: u, to: URL(filePath: m).appending(path: "\(i).manollo")) } }
    }
}
#endif
