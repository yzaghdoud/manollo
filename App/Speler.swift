import AVFoundation
import Observation
import GesprekkenKit

/// Geeft AVFoundation steeds het stukje dat nodig is, rechtstreeks ontsleuteld in het geheugen.
final class VersleuteldeBron: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let lezer: AudioLezer, uti: String
    private let rij = DispatchQueue(label: "gesprekken.audio")
    let asset: AVURLAsset
    init(_ l: AudioLezer, uti: String?) {
        lezer = l; self.uti = uti ?? "public.mp3"
        asset = AVURLAsset(url: URL(string: "gesprek://audio/\(UUID().uuidString)")!, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        super.init()
        asset.resourceLoader.setDelegate(self, queue: rij)
        // De loader houdt zijn delegate niet vast.
        objc_setAssociatedObject(asset, &Self.anker, self, .OBJC_ASSOCIATION_RETAIN)
    }
    nonisolated(unsafe) private static var anker = 0

    func resourceLoader(_ r: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource q: AVAssetResourceLoadingRequest) -> Bool {
        if let i = q.contentInformationRequest { i.contentType = uti; i.contentLength = Int64(lezer.lengte); i.isByteRangeAccessSupported = true }
        if let d = q.dataRequest {
            var p = Int(d.currentOffset)
            let eind = d.requestsAllDataToEndOfResource ? lezer.lengte : min(lezer.lengte, Int(d.requestedOffset) + d.requestedLength)
            do { while p < eind, !q.isCancelled { let s = try lezer.lees(vanaf: p, aantal: min(262_144, eind - p)); d.respond(with: s); p += s.count } }
            catch { q.finishLoading(with: error); return true }
        }
        if !q.isCancelled { q.finishLoading() }
        return true
    }
}

@MainActor @Observable final class Speler {
    private(set) var klaar = false
    private(set) var speelt = false
    private(set) var tijd = 0.0
    private(set) var duur = 0.0
    private(set) var fout: String?
    /// Zo ver kun je uitzoomen: dan past het hele gesprek in beeld.
    var kleinsteZoom = 0.05
    /// Hier vanzelf stoppen, bij het beluisteren van een fragment.
    private(set) var tot: Double?
    var snelheid: Float = 1 { didSet { p.defaultRate = snelheid; if speelt { p.rate = snelheid } } }
    @ObservationIgnored private let p = AVPlayer()
    @ObservationIgnored private var bron: VersleuteldeBron?
    @ObservationIgnored private var slepen = false
    @ObservationIgnored private var beurt = 0

    init() {
        p.actionAtItemEnd = .pause
        p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.klaar else { return }
                if !self.slepen { self.tijd = t.seconds }
                self.speelt = self.p.rate > 0
                if let e = self.tot, !self.slepen, t.seconds >= e { self.stopFragment() }
            }
        }
    }

    func laad(_ l: AudioLezer, uti: String?) {
        leeg(); beurt += 1
        let b = VersleuteldeBron(l, uti: uti), mijn = beurt; bron = b
        Task {
            do {
                let d = try await b.asset.load(.duration).seconds
                guard mijn == beurt else { return }
                let i = AVPlayerItem(asset: b.asset); i.audioTimePitchAlgorithm = .timeDomain
                p.replaceCurrentItem(with: i); duur = d.isFinite ? d : 0; klaar = true
                if tijd > 0 { naar(tijd) }
            } catch { if mijn == beurt { fout = "Deze audio kan niet worden afgespeeld." } }
        }
    }
    func leeg() { beurt += 1; p.pause(); p.replaceCurrentItem(with: nil); bron = nil; klaar = false; speelt = false; tijd = 0; duur = 0; fout = nil; tot = nil }
    func wissel() {
        guard klaar else { return }
        tot = nil
        if p.rate > 0 { p.pause(); speelt = false } else { if duur > 0, tijd >= duur - 0.3 { naar(0) }; p.play(); speelt = true }
    }
    func speel(vanaf s: Double, tot e: Double? = nil) { naar(s); guard klaar else { return }; tot = e; p.play(); speelt = true }
    func stopFragment() { guard tot != nil else { return }; tot = nil; p.pause(); speelt = false }
    func naar(_ s: Double) {
        tot = nil
        tijd = max(0, duur > 0 ? min(s, duur) : s)
        guard klaar else { return }
        slepen = true
        p.seek(to: CMTime(seconds: tijd, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] af in if af { Task { @MainActor in self?.slepen = false } } }
    }
    #if DEBUG
    var toestand: String { "rate \(p.rate) status \(p.currentItem?.status.rawValue ?? -1) tcs \(p.timeControlStatus.rawValue) wacht \(p.reasonForWaitingToPlay?.rawValue ?? "nee") fout \(String(describing: p.currentItem?.error)) \(String(describing: p.error)) klok \(p.currentTime().seconds) slepen \(slepen)" }
    func stil() { if Proef.argument("-geluid") != nil { p.volume = 0.01 } else { p.isMuted = true } }
    #endif
    /// De tijd van dit moment, voor vloeiend meelopen.
    var exact: Double { speelt && !slepen ? p.currentTime().seconds : tijd }
    func spring(_ s: Double) { naar(tijd + s) }
}
