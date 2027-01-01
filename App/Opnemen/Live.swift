import AVFoundation
import CoreAudio
import GesprekkenKit
import Observation

/// Haalt ruis en echo weg vóórdat de anderen je horen. Je kiest in Teams of Meet de microfoon "Manollo"; die krijgt van hier het schone geluid.
/// Je echte microfoon gaat pas aan als een app die schijnmicrofoon gebruikt.
@MainActor @Observable final class Live {
    static let uidMic = Uitgave.geluid + ".microfoon", uidUit = Uitgave.geluid + ".doorvoer"
    /// Of het stuurprogramma op deze Mac staat.
    private(set) var aanwezig = false
    /// Of er nu een app door het filter praat.
    private(set) var bezig = false
    private(set) var fout: String?
    var aan = UserDefaults.standard.object(forKey: "liveFilter") as? Bool ?? true { didSet { UserDefaults.standard.set(aan, forKey: "liveFilter"); zet() } }
    @ObservationIgnored private var lijn: Lijn?
    @ObservationIgnored private var aangemeld: AudioObjectID = 0

    /// Elke seconde: staat de schijnmicrofoon er nog, en gebruikt iemand hem?
    func kijk(_ k: Schoonmaak.Keuze, mic: () -> Kern.Mic?) {
        let u = Kern.apparaat(Self.uidUit); aanwezig = u != nil
        guard let u else { aangemeld = 0; stop(); return }
        if aangemeld != u { zet() } // ook nadat het geluidssysteem van macOS opnieuw is gestart
        let m = aan ? Kern.apparaat(Self.uidMic) : nil, nodig = m.map { Kern.getal($0, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0 } ?? false
        guard nodig else { stop(); return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }; fout = "De microfoon staat uit voor Manollo."; return }
        let echte = mic()
        if let l = lijn, l.leeft, l.mic == echte, l.metEcho == k.echo { l.zet(k); return }
        stop()
        do { guard let echte else { throw Fout("Er is geen microfoon aangesloten.") }; lijn = try Lijn(mic: echte, naar: u, k); bezig = true; fout = nil } catch { fout = error.localizedDescription }
    }
    private func zet() {
        guard let u = Kern.apparaat(Self.uidUit) else { aangemeld = 0; return }
        aangemeld = Kern.zetTekst(u, Kern.code("gaan"), aan ? "1" : "0") ? u : 0
        if !aan { stop() }
    }
    private func stop() { if lijn != nil { lijn?.stop(); lijn = nil }; if bezig { bezig = false } }

    /// Echte microfoon erin, schoon geluid eruit.
    private final class Lijn: @unchecked Sendable {
        let mic: Kern.Mic, metEcho: Bool
        private let schoon: Schoonmaak, door = Doorgeef(), naar: AudioObjectID, slot = NSLock()
        private var vanger: Vanger?, loop: AudioDeviceIOProcID?, laatste = Date.now
        private let rij = DispatchQueue(label: "gesprekken.live", qos: .userInteractive)
        init(mic m: Kern.Mic, naar u: AudioObjectID, _ k: Schoonmaak.Keuze) throws {
            mic = m; naar = u; metEcho = k.echo; schoon = Schoonmaak(k, sterkte: 100)
            vanger = try Vanger(mic: m, computer: k.echo) { [weak self] s in
                guard let self else { return }
                let x = self.slot.withLock { self.laatste = .now; return (try? self.schoon.neem(mic: s.mic, anderen: s.anderen, hz: s.hz))?.mic }
                if let x { self.door.geef(x) }
            }
            let door = door
            var s = AudioDeviceCreateIOProcIDWithBlock(&loop, u, rij) { _, _, _, uit, _ in
                for b in UnsafeMutableAudioBufferListPointer(uit) { if let p = b.mData?.assumingMemoryBound(to: Float.self) { door.neem(p, Int(b.mDataByteSize) / 4) } }
            }
            if s == noErr { s = AudioDeviceStart(u, loop) }
            guard s == noErr else { stop(); throw Fout("Het live filter kan niet starten (\(s)).") }
        }
        var leeft: Bool { slot.withLock { laatste.timeIntervalSinceNow > -2.5 } }
        func zet(_ k: Schoonmaak.Keuze) { slot.withLock { if schoon.keuze != k { schoon.keuze = k } } }
        func stop() { vanger?.stop(); vanger = nil; if let l = loop { AudioDeviceStop(naar, l); AudioDeviceDestroyIOProcID(naar, l); loop = nil } }
        deinit { stop() }
    }
}
