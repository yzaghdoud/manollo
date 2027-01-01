import AppKit
import Carbon.HIToolbox

/// De toets waarmee je dicteert. Een combinatie werkt zonder toestemming; voor één losse toets moet macOS de app laten meeluisteren met het toetsenbord.
struct Dicteertoets: Codable, Equatable {
    enum Soort: String, Codable, CaseIterable { case combinatie, rechterOption, rechterCommand, fn }
    var soort = Soort.combinatie
    var code = UInt32(kVK_ANSI_D), vlaggen = UInt32(controlKey | optionKey), teken = "D"
    var los: Bool { soort != .combinatie }
    var naam: String {
        switch soort {
        case .combinatie: [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { vlaggen & UInt32($0.0) != 0 }.map(\.1).joined() + teken
        case .rechterOption: "rechter ⌥"
        case .rechterCommand: "rechter ⌘"
        case .fn: "fn"
        }
    }
    fileprivate var losseCode: Int64 { switch soort { case .rechterOption: Int64(kVK_RightOption); case .rechterCommand: Int64(kVK_RightCommand); default: Int64(kVK_Function) } }
    fileprivate var losseVlag: CGEventFlags { switch soort { case .rechterOption: .maskAlternate; case .rechterCommand: .maskCommand; default: .maskSecondaryFn } }
    /// De vlaggen die meedoen als je deze toets vasthoudt en dan Escape indrukt.
    fileprivate var bijEscape: UInt32 { switch soort { case .combinatie: vlaggen; case .rechterOption: UInt32(optionKey); case .rechterCommand: UInt32(cmdKey); case .fn: 0 } }

    /// Van een toetsaanslag naar een combinatie. Nil als die niet kan: zonder ⌘, ⌥ of ⌃ zou je die toets kwijt zijn om te typen.
    static func van(_ e: NSEvent) -> Dicteertoets? {
        let v = e.modifierFlags, functie = (Int(e.keyCode)).isFunctietoets
        var c: UInt32 = 0; if v.contains(.control) { c |= UInt32(controlKey) }; if v.contains(.option) { c |= UInt32(optionKey) }; if v.contains(.shift) { c |= UInt32(shiftKey) }; if v.contains(.command) { c |= UInt32(cmdKey) }
        guard functie || c & UInt32(controlKey | optionKey | cmdKey) != 0, e.keyCode != UInt16(kVK_Escape) else { return nil }
        let t: String = switch Int(e.keyCode) { case kVK_Space: "spatie"; case kVK_Return: "↩"; case kVK_Tab: "⇥"; case kVK_Delete: "⌫"; default: functie ? Int(e.keyCode).functienaam : (e.charactersIgnoringModifiers ?? "?").uppercased() }
        return .init(soort: .combinatie, code: UInt32(e.keyCode), vlaggen: c, teken: t)
    }
}
private extension Int {
    static let functies = [kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"]
    var isFunctietoets: Bool { Self.functies[self] != nil }
    var functienaam: String { Self.functies[self] ?? "" }
}

/// Luistert naar alleen de dicteertoets. Andere toetsen worden niet bekeken of bewaard.
@MainActor final class Sneltoets {
    var neer: () -> Void = {}, los: () -> Void = {}, escape: () -> Void = {}
    /// Terwijl de losse toets vastzat, kwam er een andere toets bij: je was dus aan het typen.
    var anders: () -> Void = {}
    private var hoofd: EventHotKeyRef?, stoppers: [EventHotKeyRef] = [], vanger: EventHandlerRef?, tap: CFMachPort?, bron: CFRunLoopSource?
    private var toets: Dicteertoets?, vast = false
    private static let merk = OSType(0x47535044) // GSPD

    init() {
        var s = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetEventDispatcherTarget(), { _, e, ik in
            guard let e, let ik else { return OSStatus(eventNotHandledErr) }
            var i = EventHotKeyID(); GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &i)
            let neer = GetEventKind(e) == UInt32(kEventHotKeyPressed), z = Unmanaged<Sneltoets>.fromOpaque(ik).takeUnretainedValue()
            guard i.signature == 0x47535044 else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { if i.id == 1 { if neer { z.neer() } else { z.los() } } else if neer { z.escape() } }
            return noErr
        }, 2, &s, Unmanaged.passUnretained(self).toOpaque(), &vanger)
    }

    static var magLuisteren: Bool { CGPreflightListenEventAccess() }
    /// Geeft terug of de toets werkt. Een combinatie die een andere app al heeft, lukt niet.
    @discardableResult func zet(_ t: Dicteertoets?) -> Bool {
        if let h = hoofd { UnregisterEventHotKey(h); hoofd = nil }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }; if let bron { CFRunLoopRemoveSource(CFRunLoopGetMain(), bron, .commonModes) }; tap = nil; bron = nil
        toets = t; vast = false
        guard let t else { return true }
        if !t.los { return RegisterEventHotKey(t.code, t.vlaggen, EventHotKeyID(signature: Self.merk, id: 1), GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &hoofd) == noErr }
        guard Self.magLuisteren else { return false }
        let wat = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue)
        guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: wat, callback: { _, s, e, ik in
            if let ik { let z = Unmanaged<Sneltoets>.fromOpaque(ik).takeUnretainedValue(), c = e.getIntegerValueField(.keyboardEventKeycode), v = e.flags; MainActor.assumeIsolated { z.hoor(s, c, v) } }
            return Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = p; bron = CFMachPortCreateRunLoopSource(nil, p, 0); CFRunLoopAddSource(CFRunLoopGetMain(), bron, .commonModes); CGEvent.tapEnable(tap: p, enable: true)
        return true
    }
    private func hoor(_ s: CGEventType, _ c: Int64, _ v: CGEventFlags) {
        if s == .tapDisabledByTimeout || s == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return }
        guard let t = toets, t.los else { return }
        if s == .keyDown { if vast, c != Int64(kVK_Escape) { anders() }; return }
        guard c == t.losseCode else { return }
        let nu = v.contains(t.losseVlag); guard nu != vast else { return }
        vast = nu; if nu { neer() } else { los() }
    }
    /// Escape is alleen van ons zolang er wordt gedicteerd.
    func vangEscape(_ aan: Bool) {
        for h in stoppers { UnregisterEventHotKey(h) }; stoppers = []
        guard aan else { return }
        for v in Set([0, toets?.bijEscape ?? 0]) where v != UInt32(cmdKey | optionKey) { // ⌥⌘Esc blijft Forceer stop.
            var h: EventHotKeyRef?; if RegisterEventHotKey(UInt32(kVK_Escape), v, EventHotKeyID(signature: Self.merk, id: 2), GetEventDispatcherTarget(), 0, &h) == noErr, let h { stoppers.append(h) }
        }
    }
}
