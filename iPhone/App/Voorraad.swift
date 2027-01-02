import Foundation
import Inleveren
import Observation

/// Een opname die nog op de iPhone staat. Het geluid zelf is hier niet te openen.
struct Stuk: Codable, Identifiable, Equatable {
    let id: String
    var titel: String
    let start: Date
    var duur = 0.0
    /// Netjes gestopt. Anders haalt de Mac eruit wat er staat.
    var klaar = false
    /// Met AirDrop verstuurd. Of het aankwam weet de iPhone dan niet.
    var verstuurd: Date?
    /// De Mac heeft bevestigd dat elke byte klopt.
    var opMac: Date?
    /// De openbare sleutel waarmee deze opname is dichtgemaakt.
    let sleutel: Data
}

@MainActor @Observable final class Voorraad {
    private(set) var stukken: [Stuk] = []
    private(set) var mac: Koppelcode?
    nonisolated static let map: URL = {
        var m = URL.applicationSupportDirectory.appending(path: "opnames", directoryHint: .isDirectory)
        // Ook te schrijven als het scherm op slot gaat. Nooit mee in een reservekopie.
        try? FileManager.default.createDirectory(at: m, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var w = URLResourceValues(); w.isExcludedFromBackup = true; try? m.setResourceValues(w)
        return m
    }()
    nonisolated static func plek(_ id: String, _ soort: String) -> URL { map.appending(path: id + "." + soort) }

    init() {
        mac = Sleutelbos.lees().flatMap(Koppelcode.init)
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.map, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "json" {
            guard var s = try? JSONDecoder().decode(Stuk.self, from: Data(contentsOf: u)) else { continue }
            if !s.klaar, FileManager.default.fileExists(atPath: Self.plek(s.id, "gsp").path) { s.klaar = true }
            // Gestopt voordat er iets stond: daar is niets van te redden.
            if !s.klaar, ((try? Self.plek(s.id, "gspa").resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) < 1000 { Self.ruimOp(s.id); continue }
            stukken.append(s)
        }
        sorteer(); ruimOudOp()
    }
    var wachtend: [Stuk] { stukken.filter { $0.opMac == nil } }
    var opMac: [Stuk] { stukken.filter { $0.opMac != nil } }
    /// Wat veilig op de Mac staat, blijft hier nog een week als reserve.
    func ruimOudOp() { wis(stukken.filter { ($0.opMac ?? .distantFuture) < Date(timeIntervalSinceNow: -7 * 86400) }.map(\.id)) }

    func koppel(_ k: Koppelcode?) { mac = k; Sleutelbos.zet(k?.tekst) }
    private func sorteer() { stukken.sort { $0.start > $1.start } }
    nonisolated static func schrijf(_ s: Stuk) throws { try JSONEncoder().encode(s).write(to: map.appending(path: s.id + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    func zet(_ s: Stuk) { if let i = stukken.firstIndex(where: { $0.id == s.id }) { stukken[i] = s } else { stukken.append(s); sorteer() }; try? Self.schrijf(s) }
    private static func ruimOp(_ id: String) { for e in ["gspa", "gsp", "lopend", "json"] { try? FileManager.default.removeItem(at: plek(id, e)) } }
    func wis(_ ids: [String]) { for i in ids { Self.ruimOp(i) }; stukken.removeAll { ids.contains($0.id) } }

    // MARK: Overzetten

    /// Maakt van elke opname één bestand voor AirDrop.
    nonisolated static func pakIn(_ l: [Stuk]) throws -> [URL] {
        let m = FileManager.default.temporaryDirectory.appending(path: "overzetten-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
        let f = DateFormatter(); f.locale = Locale(identifier: "nl_NL"); f.dateFormat = "d MMMM yyyy HH.mm"
        do {
            return try l.map { s in
                let kaal = "Opname " + f.string(from: s.start); var u = m.appending(path: kaal + "." + Inlevering.extensie), n = 2
                while FileManager.default.fileExists(atPath: u.path) { u = m.appending(path: "\(kaal) \(n)." + Inlevering.extensie); n += 1 }
                try Inlevering.maak(s.id, soort: s.klaar ? .klaar : .lopend, pakket: Data(contentsOf: map.appending(path: s.id + (s.klaar ? ".gsp" : ".lopend"))), geluid: map.appending(path: s.id + ".gspa"), openbaar: s.sleutel, naar: u)
                return u
            }
        } catch { try? FileManager.default.removeItem(at: m); throw error }
    }
    /// Wat er van een vorige keer is blijven staan.
    nonisolated static func ruimTijdelijk() {
        for u in (try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix("overzetten-") { try? FileManager.default.removeItem(at: u) }
    }
    func bevestig(_ id: String) { if var s = stukken.first(where: { $0.id == id }) { s.opMac = .now; zet(s) } }
    func markeer(_ ids: [String]) { for i in ids { if var s = stukken.first(where: { $0.id == i }) { s.verstuurd = .now; zet(s) } } }
}

/// De koppeling met de Mac, in de sleutelhanger van deze iPhone. Gaat niet mee naar iCloud of een ander toestel.
enum Sleutelbos {
    private static func vak(_ n: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "nl.voorbeeld.manollo", kSecAttrAccount: n] }
    static func haal(_ n: String) -> Data? { var q = vak(n), r: CFTypeRef?; q[kSecReturnData] = true; return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil }
    static func bewaar(_ d: Data?, _ n: String) {
        guard let d else { SecItemDelete(vak(n) as CFDictionary); return }
        if SecItemUpdate(vak(n) as CFDictionary, [kSecValueData: d] as CFDictionary) == errSecItemNotFound { var q = vak(n); q[kSecValueData] = d; q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; SecItemAdd(q as CFDictionary, nil) }
    }
    private static let wat: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "nl.voorbeeld.manollo", kSecAttrAccount: "koppeling"]
    static func lees() -> String? {
        // De eerste versie bewaarde de koppeling nog als instelling.
        if let o = UserDefaults.standard.string(forKey: "koppeling") { zet(o); UserDefaults.standard.removeObject(forKey: "koppeling"); return o }
        var q = wat, r: CFTypeRef?; q[kSecReturnData] = true; guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess else { return nil }
        return (r as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func zet(_ t: String?) {
        SecItemDelete(wat as CFDictionary); guard let t else { return }
        var q = wat; q[kSecValueData] = Data(t.utf8); q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; SecItemAdd(q as CFDictionary, nil)
    }
}

enum Tijd {
    static func kort(_ s: Double) -> String { let n = Int(s), u = n / 3600; return u > 0 ? String(format: "%d:%02d:%02d", u, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }
    static func lang(_ s: Double) -> String {
        let m = Int((s / 60).rounded()); if s < 60 { return "\(Int(s)) sec" }
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) uur" : "\(m / 60) uur \(m % 60) min"
    }
    static func wanneer(_ d: Date) -> String {
        let t = d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()), k = Calendar.current
        return k.isDateInToday(d) ? "Vandaag \(t)" : k.isDateInYesterday(d) ? "Gisteren \(t)" : d.formatted(.dateTime.day().month(.wide)) + " \(t)"
    }
}
