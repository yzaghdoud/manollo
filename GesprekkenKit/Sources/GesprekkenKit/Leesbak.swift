import CryptoKit
import Foundation
import Teruglezen

/// Wat klaarligt voor de iPhone: versleutelde tekst die alleen die ene iPhone kan openen. Uitdelen kan daardoor ook als de kluis op slot is.
public final class Leesbak: @unchecked Sendable {
    public struct Verzoek: Equatable, Sendable { public let openbaar: Data, naam: String }
    public struct Lezer: Codable, Equatable, Sendable { public let openbaar: Data, naam: String, pakje: Data, sinds: Date }
    private let map: URL, slot = NSLock(), werkslot = NSLock()
    private var _lezer: Lezer?, _verzoek: Verzoek?, geweigerd = Set<Data>()
    /// Er vroeg een andere iPhone om mee te lezen.
    public var gevraagd: (@Sendable () -> Void)?
    private var lezerbestand: URL { map.appendingPathComponent("lezer.json") }
    private var lijstbestand: URL { map.appendingPathComponent("lijst.json") }

    public init(map: URL) {
        self.map = map; try? FileManager.default.createDirectory(at: map, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _lezer = (try? Data(contentsOf: lezerbestand)).flatMap { try? JSONDecoder().decode(Lezer.self, from: $0) }
    }
    public var lezer: Lezer? { slot.withLock { _lezer } }
    public var verzoek: Verzoek? { slot.withLock { _verzoek } }

    // MARK: Vragen van de iPhone

    public func antwoord(_ v: Leesvraag) -> Data? {
        switch v {
        case .meld(let o, let n):
            guard (try? P256.KeyAgreement.PublicKey(x963Representation: o)) != nil else { return nil }
            let naam = String(n.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(40))
            let (a, nieuw): (Leesantwoord, Bool) = slot.withLock {
                if let l = _lezer, l.openbaar == o { return (.goed(l.pakje), false) }
                if geweigerd.contains(o) { return (.geweigerd, false) }
                let z = Verzoek(openbaar: o, naam: naam.isEmpty ? "iPhone" : naam); defer { _verzoek = z }; return (.wacht, _verzoek != z)
            }
            if nieuw { gevraagd?() }
            return try? JSONEncoder().encode(a)
        case .lijst: return try? Data(contentsOf: lijstbestand)
        case .stuk(let n): return Leessleutel.geldig(n) ? try? Data(contentsOf: map.appendingPathComponent(n)) : nil
        }
    }

    // MARK: Beslissen

    public func weiger() { slot.withLock { if let v = _verzoek { geweigerd.insert(v.openbaar); _verzoek = nil } } }
    /// Alleen na jouw akkoord, en alleen met een open kluis. Er is altijd maar één iPhone die mag lezen.
    public func keurGoed(_ v: Verzoek, _ a: Archief) throws {
        guard verzoek == v else { throw Fout("Deze vraag is verlopen. Probeer het opnieuw op je iPhone.") }
        try werkslot.withLock {
            let k = Leessleutel.nieuw(), l = Lezer(openbaar: v.openbaar, naam: v.naam, pakje: try k.ingepakt(voor: v.openbaar, kluis: KluisMeta.openbaar(a.plek)), sinds: .now)
            leeg(); try a.bewaarLeessleutel(.init(sleutel: k.ruw, openbaar: v.openbaar))
            try schrijf(JSONEncoder().encode(l), lezerbestand)
            slot.withLock { _lezer = l; _verzoek = nil; geweigerd = [] }
        }
        try werkBij(a)
    }
    /// Zet het lezen uit. Wat op de iPhone staat gaat daar weg zodra die zich weer meldt.
    public func zetUit(_ a: Archief) throws {
        try werkslot.withLock {
            let k = a.leessleutel.flatMap { Leessleutel($0.sleutel) }, t = teller(); leeg(); slot.withLock { _lezer = nil; _verzoek = nil }
            if let k { try schrijf(JSONEncoder().encode(Leeslijst(teller: t, namen: [], uit: true, sleutel: k.lijstsleutel)), lijstbestand) }
            try a.bewaarLeessleutel(nil)
        }
    }
    /// Bij ontkoppelen: niets meer klaar hebben liggen.
    public func vergeet(_ a: Archief?) { werkslot.withLock { leeg(); slot.withLock { _lezer = nil; _verzoek = nil; geweigerd = [] }; try? a?.bewaarLeessleutel(nil) } }

    // MARK: Klaarzetten

    private var oud: Leeslijst? { (try? Data(contentsOf: lijstbestand)).flatMap { try? JSONDecoder().decode(Leeslijst.self, from: $0) } }
    /// Loopt altijd op, ook als de klok van de Mac wordt teruggezet. Zo herkent de iPhone een oude lijst.
    private func teller() -> Int64 { max(Int64(Date().timeIntervalSince1970 * 1000), (oud?.teller ?? 0) + 1) }
    private func schrijf(_ d: Data, _ u: URL) throws { try d.write(to: u, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path) }
    private func leeg() { for u in (try? FileManager.default.contentsOfDirectory(at: map, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) } }

    /// Zet klaar wat nieuw of veranderd is en haalt weg wat in de kluis weg is. Geeft terug hoeveel er veranderde.
    @discardableResult public func werkBij(_ a: Archief, stop: () -> Bool = { false }) throws -> Int {
        try werkslot.withLock {
            guard let l = lezer else { return 0 }
            // Een andere kluis, of een koppeling die hier niet is goedgekeurd: dan ligt er niets klaar.
            guard let s = a.leessleutel, s.openbaar == l.openbaar, let k = Leessleutel(s.sleutel) else { leeg(); slot.withLock { _lezer = nil }; return 0 }
            let er = Set(((try? FileManager.default.contentsOfDirectory(atPath: map.path)) ?? []).filter(Leessleutel.geldig)); var n = 0, namen: [String] = []
            for g in try a.gesprekken() {
                if stop() { return n }
                // Kan net zijn weggegooid.
                guard let x = try? a.leesgesprek(g) else { continue }
                let (naam, pak) = try k.dicht(x); namen.append(naam)
                if !er.contains(naam) { try schrijf(pak(), map.appendingPathComponent(naam)); n += 1 }
            }
            namen.sort(); let oud = oud; if oud?.namen != namen || oud?.klopt(k.lijstsleutel) != true { try schrijf(JSONEncoder().encode(Leeslijst(teller: teller(), namen: namen, sleutel: k.lijstsleutel)), lijstbestand) }
            for w in er.subtracting(namen) { try? FileManager.default.removeItem(at: map.appendingPathComponent(w)); n += 1 }
            return n
        }
    }
}

extension Archief {
    struct Leeskoppeling: Codable { let sleutel: Data, openbaar: Data }
    var leessleutel: Leeskoppeling? { (try? db.rijen("SELECT waarde FROM instelling WHERE sleutel = 'iphone_lezer'").first?.blob("waarde")).flatMap { try? JSONDecoder().decode(Leeskoppeling.self, from: $0) } }
    func bewaarLeessleutel(_ k: Leeskoppeling?) throws {
        guard let k else { return try db.uitvoeren("DELETE FROM instelling WHERE sleutel = 'iphone_lezer'") }
        try db.uitvoeren("INSERT INTO instelling (sleutel, waarde) VALUES ('iphone_lezer', ?) ON CONFLICT (sleutel) DO UPDATE SET waarde = excluded.waarde", [.blob(JSONEncoder().encode(k))])
    }

    /// De tekst van één gesprek, zoals hij op de iPhone komt.
    func leesgesprek(_ g: Gesprek) throws -> Leesgesprek {
        let i = try inhoud(g.id), mensen = i.personen.sorted { $0.volgorde < $1.volgorde }
        var plek: [Int: Int] = [:]; for (n, p) in mensen.enumerated() { for s in p.sprekers { plek[s] = n } }
        func deel(_ kop: String, _ t: String) -> String? { let t = t.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : kop.isEmpty ? t : "### \(kop)\n\(t)" }
        func punten(_ l: [String]) -> String { l.map { "- " + $0 }.joined(separator: "\n") }
        let notities = [deel("Samengevat door Claude", i.notule), deel("", punten(i.samenvatting?.punten ?? [])), deel("", i.notities) ?? deel("Kernpunten", punten(i.kernpunten)), deel("Eigen notities", i.eigenNotities)].compactMap { $0 }.joined(separator: "\n")
        let bron = g.eigen ? try db.rijen("SELECT bron_id FROM gesprek WHERE id = ?", [.tekst(g.id)]).first?.tekst("bron_id") : nil
        return .init(id: g.id, titel: g.titel, start: g.start, duur: g.duur, map: i.mappen.first, opname: bron, kort: i.samenvatting?.kort ?? "", notities: notities,
            mensen: mensen.map { .init(naam: $0.naam, bekend: $0.bekend, tijd: $0.tijd) }, zinnen: i.alineas.map { .init(wie: $0.spreker.flatMap { plek[$0] }, start: $0.start, tekst: $0.tekst) },
            taken: i.acties.map { .init(wie: $0.eigenaar, tekst: $0.rest ?? $0.titel, klaar: $0.klaar) })
    }
}
