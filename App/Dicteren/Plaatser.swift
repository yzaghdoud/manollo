import AppKit
import Carbon.HIToolbox
import GesprekkenKit

/// Zet tekst op de plek van de cursor in een andere app: plakken, anders typen, anders klaarzetten om te kopiëren.
@MainActor enum Plaatser {
    enum Reden: Equatable { case geenToestemming, wachtwoordveld, andereApp, nietGelukt }
    enum Uitkomst: Equatable {
        /// `zeker` is niet waar als we niet kunnen zien of de tekst aankwam, zoals in Citrix.
        case geplaatst(zeker: Bool)
        case klaar(Reden)
    }
    /// Apps die een andere computer laten zien. Die halen het klembord op hun eigen manier op, of helemaal niet.
    private static let veraf = ["com.citrix.receiver", "com.citrix.XenAppViewer", "com.microsoft.rdc", "com.vmware.horizon", "com.omnissa.horizon", "com.teamviewer", "com.parallels.client"]
    static func isVeraf(_ b: String?) -> Bool { b.map { x in veraf.contains { x.hasPrefix($0) } } ?? false }

    // MARK: Toestemming

    /// Vanaf macOS 27.3 kun je per app toestemming geven. Manollo vraagt nooit toegang tot je hele Mac: dan kon de app ook bij je foto's, berichten en websites.
    static var perApp: Bool { if #available(macOS 27.3, *) { true } else { false } }
    /// Of er tekst in deze app mag.
    static func mag(in b: String?) -> Bool {
        if #available(macOS 27.3, *) { return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier: b.map { $0 as CFString } ?? kAXTrustedCheckTargetAllApplications] as CFDictionary) }
        return CGPreflightPostEventAccess() || AXIsProcessTrusted()
    }
    enum Bereik { case geen, gekozen, alles }
    static var bereik: Bereik { mag(in: nil) ? .alles : perApp && AXIsProcessTrusted() ? .gekozen : .geen }
    /// Vanaf macOS 27.3 stelt macOS de vraag niet voor een app die nog niet in de lijst staat. Daarom gaat de lijst zelf open; het venstertje zegt wat je daar doet.
    static func vraagToestemming() {
        if !perApp { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) }
        openLijst()
    }
    static func openLijst() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
    /// Het oude klembord teruggeven kan alleen als we het eerst mogen lezen. macOS vraagt daar apart toestemming voor.
    static var magKlembord: Bool { NSPasteboard.general.accessBehavior == .alwaysAllow }
    /// Lezen laat macOS de vraag stellen. Wat erop staat, gebruiken we hier niet.
    static func vraagKlembord() { _ = NSPasteboard.general.string(forType: .string) }

    // MARK: Plaatsen

    static func plaats(_ tekst: String, in app: NSRunningApplication?) async -> Uitkomst {
        func zelfde() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier }
        guard let app, zelfde() else { return .klaar(.andereApp) }
        if app == .current {
            guard let v = NSApp.keyWindow?.firstResponder as? NSTextView, v.isEditable else { return .klaar(.nietGelukt) }
            v.insertText(tekst, replacementRange: v.selectedRange()); return .geplaatst(zeker: true)
        }
        guard !IsSecureEventInputEnabled() else { return .klaar(.wachtwoordveld) }
        guard mag(in: app.bundleIdentifier) else { return .klaar(.geenToestemming) }
        // Je vingers zijn misschien nog niet helemaal van de toetsen.
        for _ in 0..<25 where !CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        guard zelfde() else { return .klaar(.andereApp) }
        let ver = isVeraf(app.bundleIdentifier)
        if magKlembord, let oud = Klembord.bewaar(.general) {
            let p = Plakwaar(tekst); p.zet(.general); let stand = NSPasteboard.general.changeCount
            // Een andere computer moet eerst merken dat er iets nieuws op het klembord staat.
            if ver { try? await Task.sleep(for: .milliseconds(250)) }
            toets(Toetsen.v, .maskCommand)
            let gehaald = await p.wacht(ver ? 1.5 : 2.5)
            if gehaald { try? await Task.sleep(for: .milliseconds(ver ? 700 : 200)) }
            // Kopieerde je intussen zelf iets, dan blijft dat staan.
            if NSPasteboard.general.changeCount == stand { oud.zetTerug(.general) }
            if gehaald { return .geplaatst(zeker: !ver) }
            guard ver, zelfde() else { return .klaar(.nietGelukt) }
        }
        return await typ(tekst, ver: ver, zolang: zelfde) ? .geplaatst(zeker: !ver) : .klaar(.andereApp)
    }

    // MARK: Toetsen

    /// In de proef gaat een toets naar het eigen testvenster, nooit naar een andere app.
    static var stuur: (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }
    private static func toets(_ c: CGKeyCode, _ v: CGEventFlags, tekst: String? = nil) {
        let s = CGEventSource(stateID: .privateState)
        for neer in [true, false] {
            guard let e = CGEvent(keyboardEventSource: s, virtualKey: c, keyDown: neer) else { return }
            e.flags = v; if let tekst { let u = Array(tekst.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
            stuur(e)
        }
    }
    static func typ(_ t: String, ver: Bool, zolang: () -> Bool) async -> Bool {
        if ver {
            // Een andere computer wil echte toetsen zien, een voor een.
            let k = Toetsen.kaart()
            for c in t {
                guard zolang() else { return false }
                if c == "\n" { toets(CGKeyCode(kVK_Return), .maskShift, tekst: "\r") } else if let (code, v) = k[c] { toets(code, v, tekst: String(c)) } else { toets(0, [], tekst: String(c)) }
                try? await Task.sleep(for: .milliseconds(7))
            }
            return true
        }
        for (n, r) in t.components(separatedBy: "\n").enumerated() {
            // Shift erbij: in Teams en chats verstuurt een losse Return je bericht.
            if n > 0 { toets(CGKeyCode(kVK_Return), .maskShift, tekst: "\r") }
            var stuk = ""
            func stuur() { if !stuk.isEmpty { toets(0, [], tekst: stuk); stuk = "" } }
            for c in r { if stuk.utf16.count + c.utf16.count > 18 { guard zolang() else { return false }; stuur(); try? await Task.sleep(for: .milliseconds(6)) }; stuk.append(c) }
            guard zolang() else { return false }; stuur()
        }
        return true
    }
}

/// Welke toets bij welk teken hoort op het toetsenbord van nu.
@MainActor enum Toetsen {
    static func kaart() -> [Character: (CGKeyCode, CGEventFlags)] {
        guard let b = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(b, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data; var uit: [Character: (CGKeyCode, CGEventFlags)] = [:]
        d.withUnsafeBytes { r in
            guard let l = r.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for (m, v) in [(0, CGEventFlags()), (shiftKey, .maskShift), (optionKey, .maskAlternate), (shiftKey | optionKey, [.maskShift, .maskAlternate])] as [(Int, CGEventFlags)] {
                for c in 0..<UInt16(51) {
                    var dood: UInt32 = 0, n = 0, s = [UniChar](repeating: 0, count: 4)
                    guard UCKeyTranslate(l, c, UInt16(kUCKeyActionDown), UInt32(m >> 8) & 255, UInt32(LMGetKbdType()), OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &dood, 4, &n, &s) == noErr, n == 1 else { continue }
                    let t = String(utf16CodeUnits: s, count: n); if let x = t.first, uit[x] == nil, x.asciiValue.map({ $0 >= 32 }) ?? true { uit[x] = (CGKeyCode(c), v) }
                }
            }
        }
        return uit
    }
    static var v: CGKeyCode { kaart()["v"]?.0 ?? CGKeyCode(kVK_ANSI_V) }
}

/// Wat er op het klembord stond, met alle vormen die een app erbij zette.
struct Klembord {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]
    /// Nil als het niet te bewaren is. Een gekopieerd wachtwoord blijft met rust: dan blijven we van het klembord af.
    static func bewaar(_ p: NSPasteboard) -> Klembord? {
        let t = p.types ?? []
        if t.contains(where: { $0.rawValue == "org.nspasteboard.ConcealedType" || $0.rawValue.contains("promised-file") }) { return nil }
        let l = (p.pasteboardItems ?? []).map { i in i.types.compactMap { t in i.data(forType: t).map { (t, $0) } } }
        // Stond er iets wat we niet kunnen lezen, dan kunnen we het ook niet teruggeven.
        return !t.isEmpty && l.allSatisfy(\.isEmpty) ? nil : .init(items: l)
    }
    func zetTerug(_ p: NSPasteboard) {
        p.clearContents()
        let l = items.filter { !$0.isEmpty }.map { i in let x = NSPasteboardItem(); for (t, d) in i { x.setData(d, forType: t) }; return x }
        if !l.isEmpty { p.writeObjects(l) }
    }
}
/// De tekst op het klembord, pas geleverd als een app erom vraagt. Zo weten we of het plakken lukte.
final class Plakwaar: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let tekst: String, slot = NSLock()
    private var op = false
    var gehaald: Bool { slot.withLock { op } }
    init(_ t: String) { tekst = t }
    func zet(_ p: NSPasteboard) {
        // Alleen op deze Mac, dus niet naar je iPhone; en klembordapps weten dat ze dit niet hoeven te bewaren.
        p.prepareForNewContents(with: .currentHostOnly)
        let i = NSPasteboardItem(); i.setDataProvider(self, forTypes: [.string])
        for t in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType", "org.nspasteboard.AutoGeneratedType"] { i.setData(Data(), forType: .init(t)) }
        p.writeObjects([i])
    }
    func pasteboard(_ p: NSPasteboard?, item: NSPasteboardItem, provideDataForType t: NSPasteboard.PasteboardType) { slot.withLock { op = true }; item.setString(tekst, forType: t) }
    @MainActor func wacht(_ s: Double) async -> Bool { let e = Date().addingTimeInterval(s); while !gehaald, Date() < e { try? await Task.sleep(for: .milliseconds(15)) }; return gehaald }
}
