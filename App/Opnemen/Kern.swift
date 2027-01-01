import AVFoundation
import CoreAudio
import GesprekkenKit

/// Kleine schil om de geluidsfuncties van macOS.
enum Kern {
    static let systeem = AudioObjectID(kAudioObjectSystemObject)
    private static func adres(_ s: AudioObjectPropertySelector, _ b: AudioObjectPropertyScope) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: b, mElement: kAudioObjectPropertyElementMain) }

    static func getal<T: BinaryInteger>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ leeg: T) -> T { lees(o, s, leeg) }
    static func maat(_ o: AudioObjectID) -> Double { lees(o, kAudioDevicePropertyNominalSampleRate, 0.0) }
    private static func lees<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ leeg: T) -> T {
        var a = adres(s, kAudioObjectPropertyScopeGlobal), n = UInt32(MemoryLayout<T>.size), v = leeg
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? v : leeg
    }
    static func tekst(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String {
        var a = adres(s, kAudioObjectPropertyScopeGlobal), n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), v: Unmanaged<CFString>?
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? (v?.takeRetainedValue() as String? ?? "") : ""
    }
    static func rij(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ b: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = adres(s, b), n = UInt32(0)
        guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var r = [AudioObjectID](repeating: 0, count: Int(n) / 4)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &r) == noErr ? Array(r.prefix(Int(n) / 4)) : []
    }

    static func code(_ s: String) -> AudioObjectPropertySelector { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static func zetTekst(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ v: String) -> Bool {
        var a = adres(s, kAudioObjectPropertyScopeGlobal), t = v as CFString
        return withUnsafePointer(to: &t) { AudioObjectSetPropertyData(o, &a, 0, nil, UInt32(MemoryLayout<CFString>.size), $0) } == noErr
    }
    /// Zoekt een apparaat op zijn vaste kenmerk, ook als het verborgen is.
    static func apparaat(_ uid: String) -> AudioObjectID? {
        var a = adres(kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal), u = uid as CFString, o = AudioObjectID(0), n = UInt32(4)
        return withUnsafePointer(to: &u) { AudioObjectGetPropertyData(systeem, &a, UInt32(MemoryLayout<CFString>.size), $0, &n, &o) } == noErr && o != 0 ? o : nil
    }

    // MARK: Apps

    struct Proces { let object: AudioObjectID, bundel: String, mic: Bool, geluid: Bool }
    static func processen() -> [Proces] {
        rij(systeem, kAudioHardwarePropertyProcessObjectList).compactMap { o in
            let mic = getal(o, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0, geluid = getal(o, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
            guard mic || geluid else { return nil }
            return .init(object: o, bundel: tekst(o, kAudioProcessPropertyBundleID), mic: mic, geluid: geluid)
        }
    }
    static var zelf: AudioObjectID? {
        var a = adres(kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal), pid = getpid(), o = AudioObjectID(0), n = UInt32(4)
        return AudioObjectGetPropertyData(systeem, &a, UInt32(MemoryLayout<pid_t>.size), &pid, &n, &o) == noErr && o != 0 ? o : nil
    }

    // MARK: Microfoons

    struct Mic: Equatable { let object: AudioObjectID, uid: String, naam: String }
    private static func mic(_ o: AudioObjectID) -> Mic? {
        guard o != 0, !rij(o, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty else { return nil }
        let soort = getal(o, kAudioDevicePropertyTransportType, UInt32(0))
        // Krisp en Teams zetten een schijnmicrofoon neer; wij willen de echte.
        guard soort != kAudioDeviceTransportTypeVirtual, soort != kAudioDeviceTransportTypeAggregate else { return nil }
        return .init(object: o, uid: tekst(o, kAudioDevicePropertyDeviceUID), naam: tekst(o, kAudioObjectPropertyName))
    }
    static func mics() -> [Mic] { rij(systeem, kAudioHardwarePropertyDevices).compactMap(mic) }
    /// De microfoon die het overleg gebruikt, anders de standaardmicrofoon, anders de ingebouwde.
    static func besteMic(voor p: [Proces]) -> Mic? {
        for x in p where x.mic { for d in rij(x.object, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput) { if let m = mic(d) { return m } } }
        if let m = mic(getal(systeem, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0))) { return m }
        let alle = rij(systeem, kAudioHardwarePropertyDevices)
        return alle.filter { getal($0, kAudioDevicePropertyTransportType, UInt32(0)) == kAudioDeviceTransportTypeBuiltIn }.lazy.compactMap(mic).first ?? alle.lazy.compactMap(mic).first
    }
}

/// Neemt de microfoon en alles wat de Mac laat horen tegelijk op, op dezelfde klok. Er hoeft geen apparaat te worden gekozen in Teams of Meet.
final class Vanger: @unchecked Sendable {
    struct Stuk { let mic: [Float], anderen: [Float], hz: Double }
    let mic: Kern.Mic?
    /// Of het computergeluid meekomt. Zonder toestemming geeft macOS het niet.
    private(set) var metComputer = false
    private var tap = AudioObjectID(0), samen = AudioObjectID(0), loop: AudioDeviceIOProcID?
    private let rij = DispatchQueue(label: "gesprekken.opname", qos: .userInteractive)

    /// `alleen`: in plaats van alles, alleen deze processen en onhoorbaar. Voor de proef.
    init(mic: Kern.Mic?, computer: Bool = true, alleen: [AudioObjectID]? = nil, _ geef: @escaping (Stuk) -> Void) throws {
        self.mic = mic
        let b = alleen.map { CATapDescription(monoMixdownOfProcesses: $0) } ?? CATapDescription(monoGlobalTapButExcludeProcesses: [Kern.zelf].compactMap { $0 })
        b.name = "Manollo"; b.isPrivate = true; b.muteBehavior = alleen == nil ? .unmuted : .muted
        if computer, AudioHardwareCreateProcessTap(b, &tap) == noErr, tap != 0 { metComputer = true }
        guard metComputer || mic != nil else { throw Fout("Er is geen microfoon en geen computergeluid om op te nemen.") }
        var d: [String: Any] = [kAudioAggregateDeviceNameKey: "Manollo", kAudioAggregateDeviceUIDKey: Uitgave.geluid + "." + UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: 1, kAudioAggregateDeviceIsStackedKey: 0]
        if let mic { d[kAudioAggregateDeviceMainSubDeviceKey] = mic.uid; d[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: mic.uid]] }
        if metComputer { d[kAudioAggregateDeviceTapListKey] = [[kAudioSubTapUIDKey: b.uuid.uuidString, kAudioSubTapDriftCompensationKey: 1]] }
        guard AudioHardwareCreateAggregateDevice(d as CFDictionary, &samen) == noErr else { stop(); throw Fout("De opname kan niet starten.") }
        let apparaat = samen, metMic = mic != nil, metTap = metComputer
        var s = AudioDeviceCreateIOProcIDWithBlock(&loop, samen, rij) { _, binnen, _, _, _ in
            let l = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: binnen))
            func mono(_ x: AudioBuffer) -> [Float] {
                let k = max(1, Int(x.mNumberChannels)), n = Int(x.mDataByteSize) / 4 / k
                guard let p = x.mData?.assumingMemoryBound(to: Float.self) else { return [] }
                if k == 1 { return Array(UnsafeBufferPointer(start: p, count: n)) }
                return (0..<n).map { i in var v: Float = 0; for j in 0..<k { v += p[i * k + j] }; return v / Float(k) }
            }
            // De microfoon komt eerst, het computergeluid is altijd de laatste.
            var c = metTap ? l.last.map(mono) ?? [] : [], m = metMic ? l.first.map(mono) ?? [] : []
            if m.isEmpty { m = .init(repeating: 0, count: c.count) }; if c.isEmpty { c = .init(repeating: 0, count: m.count) }
            if !m.isEmpty { geef(.init(mic: m, anderen: c, hz: Kern.maat(apparaat))) }
        }
        if s == noErr { s = AudioDeviceStart(samen, loop) }
        guard s == noErr else { stop(); throw Fout("De opname kan niet starten (\(s)).") }
    }
    func stop() {
        if let p = loop { AudioDeviceStop(samen, p); AudioDeviceDestroyIOProcID(samen, p); loop = nil }
        rij.sync {}
        if samen != 0 { AudioHardwareDestroyAggregateDevice(samen); samen = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { stop() }
}
