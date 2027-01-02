import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import Overdracht
import Teruglezen
import UIKit

/// De gesprekken op deze iPhone. Op de schijf staan ze versleuteld; de sleutel geeft de beveiligde chip pas vrij na Face ID of je toegangscode.
@MainActor @Observable final class Lezen {
    enum Stand: Equatable { case uit, vraagt, geweigerd, slot, opent, open }
    struct Fout: LocalizedError { let errorDescription: String?; init(_ t: String) { errorDescription = t } }
    /// Wat er blijft staan, in de sleutelhanger van dit toestel. De sleutel van de chip is hier alleen een verwijzing; daarbuiten is hij niets waard.
    private struct Staat: Codable { var kluis: Data, prive: Data, openbaar: Data, code = "", pakje: Data? = nil, lijstsleutel: Data? = nil, teller: Int64 = 0, bij: Date? = nil, geweigerd = false }
    struct Gesprek: Identifiable, Sendable {
        let naam: String, g: Leesgesprek, balk: [Leesgesprek.Stukje]
        /// Alles door elkaar zonder hoofdletters en accenten, om snel in te zoeken.
        let plat: String
        var id: String { g.id }
    }

    private(set) var gesprekken: [Gesprek] = []
    private(set) var mappen: [String] = []
    private(set) var aantal = 0
    private(set) var melding: String?
    /// Blijft staan als het slot dichtgaat, zodat je terugkomt waar je was.
    var pad: [Plek] = []
    struct Plek: Hashable { let id: String; var zin: Int?, woorden: [String] = [] }
    private var staat: Staat? { didSet { Sleutelbos.bewaar(staat.flatMap { try? JSONEncoder().encode($0) }, "lezen") } }
    private var sleutel: Leessleutel?
    private var bezig = false
    @ObservationIgnored private var context: LAContext?
    /// Telt op bij elk slot. Wat daarna nog binnenkomt van voor het slot, telt niet meer.
    @ObservationIgnored private var beurt = 0

    init() { staat = Sleutelbos.haal("lezen").flatMap { try? JSONDecoder().decode(Staat.self, from: $0) }; aantal = (try? Self.lijst())?.count ?? 0 }
    var stand: Stand {
        guard let s = staat else { return .uit }
        if s.pakje == nil { return s.geweigerd ? .geweigerd : .vraagt }
        return bezig ? .opent : sleutel == nil ? .slot : .open
    }
    var aan: Bool { staat != nil }
    var code: String { staat?.code ?? "" }
    var bijgewerkt: Date? { staat?.bij }
    /// Nog niet compleet: dan heeft het zin om snel weer te kijken.
    var wacht: Bool { stand == .vraagt || (staat?.pakje != nil && staat?.bij == nil && staat?.lijstsleutel != nil) }

    // MARK: Op de schijf

    nonisolated private static let map: URL = {
        var m = URL.applicationSupportDirectory.appending(path: "gesprekken", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: m, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var w = URLResourceValues(); w.isExcludedFromBackup = true; try? m.setResourceValues(w); return m
    }()
    nonisolated private static func lijst() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: map.path).filter(Leessleutel.geldig) }
    nonisolated private static func leeg() { for n in (try? FileManager.default.contentsOfDirectory(atPath: map.path)) ?? [] { try? FileManager.default.removeItem(at: map.appending(path: n)) } }

    // MARK: Aan en uit

    #if targetEnvironment(simulator)
    private typealias Chip = P256.KeyAgreement.PrivateKey
    private static func nieuweChip() throws -> Chip { Chip() }
    nonisolated private static func chip(_ d: Data, _ c: LAContext) throws -> Chip { try Chip(rawRepresentation: d) }
    private static func bewaarvorm(_ c: Chip) -> Data { c.rawRepresentation }
    #else
    private typealias Chip = SecureEnclave.P256.KeyAgreement.PrivateKey
    private static func nieuweChip() throws -> Chip {
        guard SecureEnclave.isAvailable, let a = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .userPresence], nil) else { throw Fout("Deze iPhone kan je gesprekken niet veilig bewaren.") }
        return try Chip(accessControl: a)
    }
    nonisolated private static func chip(_ d: Data, _ c: LAContext) throws -> Chip { try Chip(dataRepresentation: d, authenticationContext: c) }
    private static func bewaarvorm(_ c: Chip) -> Data { c.dataRepresentation }
    #endif

    /// Vraagt je Mac of deze iPhone mag meelezen.
    func zetAan(_ kluis: Data) async {
        melding = nil
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { melding = "Zet eerst een toegangscode op je iPhone. Zonder code zijn je gesprekken niet veilig."; return }
        do {
            let k = try Self.nieuweChip(), o = k.publicKey.x963Representation, c = await Task.detached { Leescode.cijfers(o, kluis: kluis) }.value
            Self.leeg(); aantal = 0; staat = Staat(kluis: kluis, prive: Self.bewaarvorm(k), openbaar: o, code: c)
        } catch { melding = (error as? Fout)?.errorDescription ?? "Het lukte niet om een sleutel te maken. Probeer het nog eens." }
    }
    /// Haalt alles van deze iPhone. Zonder de sleutel is een achtergebleven stukje ook niet meer te openen.
    func zetUit() { opSlot(); staat = nil; Self.leeg(); aantal = 0; pad = []; melding = nil }
    /// Een andere kluis: wat er stond hoort daar niet bij.
    func gekoppeld(_ kluis: Data) { if let s = staat, s.kluis != kluis { zetUit() } }

    // MARK: Slot

    func opSlot() { beurt += 1; context?.invalidate(); context = nil; sleutel = nil; gesprekken = []; mappen = []; bezig = false }
    func ontgrendel() async {
        guard stand == .slot, context == nil, let s = staat, let pakje = s.pakje else { return }
        let c = LAContext(), b = beurt; context = c; melding = nil; defer { if context === c { context = nil } }
        do { guard try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open je gesprekken.") else { return } }
        catch let f as LAError { if b == beurt, f.code == .passcodeNotSet { melding = "Zet eerst een toegangscode op je iPhone." }; return } catch { return }
        guard b == beurt else { return }
        do {
            let (prive, kluis) = (s.prive, s.kluis)
            let k = try await Task.detached { try Leessleutel.uitgepakt(pakje, met: Self.chip(prive, c), kluis: kluis) }.value
            guard b == beurt, staat?.pakje == pakje else { return }
            bezig = true; sleutel = k; if staat?.lijstsleutel != k.lijstsleutel { staat?.lijstsleutel = k.lijstsleutel }
            await laad(); if b == beurt { bezig = false }
        } catch { if b == beurt { melding = "Deze iPhone kan je gesprekken niet meer openen. Haal ze opnieuw op bij je Mac." } }
    }
    /// Opent wat nieuw is en laat los wat weg is.
    private func laad() async {
        guard let k = sleutel else { return }; let b = beurt, er = Dictionary(gesprekken.map { ($0.naam, $0) }) { a, _ in a }
        let uit = await Task.detached(priority: .userInitiated) { () -> [Gesprek] in
            let namen = (try? Self.lijst()) ?? []
            let nieuw = await withTaskGroup(of: [Gesprek].self) { t in
                let doen = namen.filter { er[$0] == nil }, per = max(8, doen.count / 6 + 1)
                for i in stride(from: 0, to: doen.count, by: per) { t.addTask { doen[i..<min(doen.count, i + per)].compactMap { Self.open($0, k) } } }
                return await t.reduce(into: []) { $0 += $1 }
            }
            return (namen.compactMap { er[$0] } + nieuw).sorted { ($0.g.start, $0.id) > ($1.g.start, $1.id) }
        }.value
        guard b == beurt else { return }
        gesprekken = uit
        var n: [String: Int] = [:]; for x in uit { if let m = x.g.map { n[Self.groep(m), default: 0] += 1 } }
        mappen = n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }
    nonisolated private static func open(_ n: String, _ k: Leessleutel) -> Gesprek? {
        guard let d = try? Data(contentsOf: map.appending(path: n)) else { return nil }
        // Beschadigd: weg ermee, dan komt hij bij de volgende keer opnieuw binnen.
        guard let g = try? k.open(n, d) else { try? FileManager.default.removeItem(at: map.appending(path: n)); return nil }
        return Gesprek(naam: n, g: g, balk: g.balk(64), plat: plat(([g.titel, g.kort, g.notities] + g.taken.map(\.tekst) + g.mensen.map(\.naam) + g.zinnen.map(\.tekst)).joined(separator: "\n")))
    }
    nonisolated static func groep(_ m: String) -> String { m.components(separatedBy: " · ").first ?? m }
    nonisolated static func plat(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Ophalen bij de Mac

    /// Haalt op wat nieuw is. Werkt ook als het slot dicht is: alles blijft versleuteld.
    func haalOp(_ l: Lijn) async throws {
        guard let s = staat else { return }
        if let k = s.lijstsleutel, let lijst = try await Zender.lijst(over: l), lijst.klopt(k) {
            guard staat?.openbaar == s.openbaar, lijst.teller >= s.teller else { return }
            if lijst.uit { zetUit(); return }
            let er = Set(try Self.lijst()); var nieuw = 0
            for n in lijst.namen where !er.contains(n) {
                try Task.checkCancellation(); guard let d = try await Zender.stuk(n, over: l) else { continue }
                guard staat?.openbaar == s.openbaar else { return }
                try d.write(to: Self.map.appending(path: n), options: [.atomic, .completeFileProtectionUnlessOpen]); nieuw += 1; aantal = er.count + nieuw
            }
            let weg = er.subtracting(lijst.namen); for n in weg { try? FileManager.default.removeItem(at: Self.map.appending(path: n)) }
            aantal = try Self.lijst().count; staat?.teller = lijst.teller; staat?.bij = .now
            if nieuw > 0 || !weg.isEmpty, !bezig { await laad() }
            return
        }
        switch try await Zender.meld(s.openbaar, naam: UIDevice.current.name, over: l) {
        case .goed(let p):
            guard staat?.openbaar == s.openbaar, p != s.pakje else { return }
            // Opnieuw goedgekeurd betekent een nieuwe sleutel; wat er stond komt opnieuw.
            opSlot(); Self.leeg(); aantal = 0; staat?.pakje = p; staat?.lijstsleutel = nil; staat?.teller = 0; staat?.bij = nil; staat?.geweigerd = false
        case .wacht: if staat?.geweigerd == true { staat?.geweigerd = false }
        case .geweigerd: if s.pakje == nil, staat?.geweigerd == false { staat?.geweigerd = true }
        }
    }

    // MARK: Zoeken

    struct Treffer: Identifiable, Sendable { let id: String, g: Gesprek, zinnen: [Int] }
    nonisolated static func zoek(_ t: String, in l: [Gesprek]) -> (woorden: [String], uit: [Treffer]) {
        let w = plat(t).split(whereSeparator: \.isWhitespace).map(String.init); guard !w.isEmpty else { return ([], []) }
        var uit: [Treffer] = []
        for g in l where w.allSatisfy({ g.plat.contains($0) }) {
            if Task.isCancelled { return (w, []) }
            var alle: [Int] = [], een: [Int] = []
            for (n, z) in g.g.zinnen.enumerated() { let p = plat(z.tekst), r = w.filter { p.contains($0) }.count; if r == w.count { alle.append(n); if alle.count == 3 { break } } else if r > 0, een.count < 3 { een.append(n) } }
            uit.append(.init(id: g.id, g: g, zinnen: alle.isEmpty ? een : alle))
        }
        return (w, uit)
    }
}
