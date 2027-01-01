import Foundation
import GesprekkenKit
import Security

/// Luistert op een plek in de eigen map van de app, dus niet op het netwerk. Alleen het eigen hulpprogramma mag iets vragen.
final class Claudepoort: @unchecked Sendable {
    #if DEBUG
    private static let naam = "c-proef"
    #else
    private static let naam = "c"
    #endif
    private let bron: DispatchSourceRead, s: Int32, pad: String
    /// Lijnen die Claude openhoudt, om te laten zien dat de verbinding werkt.
    private let lijnen = Lijnen()
    private let rij = DispatchQueue(label: "claude", qos: .userInitiated, attributes: .concurrent)

    /// `contact` meldt wie er verbonden is, en met nil dat er een hulpprogramma aanklopte dat niet bij deze versie hoort.
    /// `antwoord` krijgt de functie en de vraag; een fout gaat als uitleg terug naar Claude.
    init(contact: @escaping @Sendable ([Claudecontact]?) -> Void, antwoord: @escaping @Sendable (String, Archief.Claudevraag) async throws -> String) throws {
        let map = try Self.plek()
        let pad = map.appendingPathComponent(Self.naam).path; self.pad = pad
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        guard pad.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { throw Fout("Het pad voor Claude is te lang.") }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: pad.utf8) }
        unlink(pad)
        let s = socket(AF_UNIX, SOCK_STREAM, 0); self.s = s
        let oud = umask(0o177); let b = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }; umask(oud)
        guard b == 0, listen(s, 8) == 0 else { let e = errno; close(s); throw Fout("Claude kan niet meelezen: \(String(cString: strerror(e))).") }
        bron = DispatchSource.makeReadSource(fileDescriptor: s, queue: rij)
        bron.setEventHandler { [s, rij, lijnen] in
            let c = accept(s, nil, nil); guard c >= 0 else { return }
            rij.async {
                var een: Int32 = 1, tijd = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &een, 4); setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tijd, socklen_t(MemoryLayout<timeval>.size))
                guard Self.vertrouwd(c) else { close(c); contact(nil); return }
                let v = Self.lees(c)
                if let v, v.wat == "hallo" { lijnen.houd(c, .init(naam: v.klant ?? "", extensie: v.extensie ?? false), rij, contact); return }
                Task {
                    var uit: Data
                    do { guard let v else { throw Fout("Deze vraag klopt niet. Kijk naar de velden van het gereedschap en probeer het opnieuw.") }; uit = Data("+".utf8) + Data(try await antwoord(v.wat, v.vraag).utf8) } catch { uit = Data("!".utf8) + Data(error.localizedDescription.utf8) }
                    uit.withUnsafeBytes { var n = 0; while n < $0.count { let k = write(c, $0.baseAddress! + n, $0.count - n); if k <= 0 { break }; n += k } }
                    close(c)
                }
            }
        }
        bron.setCancelHandler { [s, lijnen] in close(s); lijnen.sluit() }
        bron.resume()
    }
    deinit { unlink(pad); bron.cancel() }

    private final class Lijnen: @unchecked Sendable {
        private let slot = NSLock(); private var open: [Int32: (Claudecontact, DispatchSourceRead)] = [:], dicht = false
        private var nu: [Claudecontact] { open.values.map(\.0) }
        func houd(_ c: Int32, _ k: Claudecontact, _ rij: DispatchQueue, _ meld: @escaping @Sendable ([Claudecontact]?) -> Void) {
            let b = DispatchSource.makeReadSource(fileDescriptor: c, queue: rij)
            b.setEventHandler { [weak self, weak b] in
                // Hier komt niets meer over; leesbaar betekent dat de ander weg is.
                var x = [UInt8](repeating: 0, count: 64); if recv(c, &x, 64, MSG_DONTWAIT) > 0 { return }; b?.cancel()
                guard let self else { return }; self.slot.lock(); self.open[c] = nil; let l = self.nu, d = self.dicht; self.slot.unlock(); if !d { meld(l) }
            }
            b.setCancelHandler { close(c) }
            slot.lock(); guard !dicht, open.count < 64 else { slot.unlock(); b.resume(); b.cancel(); return }; open[c] = (k, b); let l = nu; slot.unlock()
            b.resume(); meld(l)
        }
        func sluit() { slot.lock(); dicht = true; let l = open.values.map(\.1); open = [:]; slot.unlock(); l.forEach { $0.cancel() } }
    }

    private static func plek() throws -> URL {
        #if DELEN
        // Het hulpprogramma mag niet in de afgeschermde map van de app. Alleen dit contactpunt staat erbuiten.
        guard let thuis = getpwuid(getuid())?.pointee.pw_dir else { throw Fout("De thuismap is niet bereikbaar.") }
        let m = URL(fileURLWithPath: String(cString: thuis)).appendingPathComponent("Library/Application Support/Gesprekken testversie", isDirectory: true)
        try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); return m
        #else
        return try Plek.basis()
        #endif
    }
    /// Wat het hulpprogramma moet zijn. Zonder ontwikkelaar: precies het bestand dat in deze app zit.
    private static let eis: SecRequirement? = {
        var r: SecRequirement?, tekst = ""
        #if DELEN
        var c: SecStaticCode?, i: CFDictionary?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/gesprekken-claude") as CFURL, [], &c) == errSecSuccess, let c,
              SecCodeCopySigningInformation(c, [], &i) == errSecSuccess, let h = (i as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        tekst = "cdhash H\"" + h.map { String(format: "%02x", $0) }.joined() + "\""
        #else
        guard let team = Bundle.main.object(forInfoDictionaryKey: "Team") as? String, !team.isEmpty, let id = Bundle.main.object(forInfoDictionaryKey: "Hulp") as? String else { return nil }
        tekst = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\""
        #endif
        return SecRequirementCreateWithString(tekst as CFString, [], &r) == errSecSuccess ? r : nil
    }()

    private struct Vraag: Decodable { let wat: String, vraag: Archief.Claudevraag, klant: String?, extensie: Bool? }
    private static func lees(_ c: Int32) -> Vraag? {
        var d = Data(), b = [UInt8](repeating: 0, count: 4096)
        while d.last != 10, d.count < 65536 { let n = read(c, &b, b.count); if n <= 0 { return nil }; d.append(contentsOf: b[0..<n]) }
        return try? JSONDecoder().decode(Vraag.self, from: d)
    }
    /// Is de ander echt ons hulpprogramma? macOS controleert de handtekening van het lopende programma.
    private static func vertrouwd(_ c: Int32) -> Bool {
        var t = audit_token_t(), n = socklen_t(MemoryLayout<audit_token_t>.size), code: SecCode?
        guard getsockopt(c, 0 /* SOL_LOCAL */, 6 /* LOCAL_PEERTOKEN */, &t, &n) == 0 else { return false }
        let d = withUnsafeBytes(of: &t) { Data($0) }
        guard let eis, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: d] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], eis) == errSecSuccess
    }
}
