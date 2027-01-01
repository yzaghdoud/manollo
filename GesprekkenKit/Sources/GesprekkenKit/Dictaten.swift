import CryptoKit
import Foundation

/// Een gedicteerde tekst. Staat los van de overleggen.
public struct Dictaat: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var op: Date
    public var duur: Double
    public var tekst: String
    /// Wat het spraakmodel verstond, voordat er iets werd opgeschoond.
    public var gehoord: String
    /// In welke app het werd gedicteerd.
    public var app: String
    public var bron: String
    public init(id: String = "d-" + UUID().uuidString.lowercased(), op: Date = .now, duur: Double, tekst: String, gehoord: String = "", app: String = "", bron: String = "zelf") {
        self.id = id; self.op = op; self.duur = duur; self.tekst = tekst; self.gehoord = gehoord; self.app = app; self.bron = bron
    }
}

/// Hoe lang dictaten blijven staan. Het getal is het aantal dagen.
public enum Bewaartermijn {
    public static let niet = 0, altijd = -1, standaard = 30
    public static let keuzes = [niet, 1, 7, 30, 90, 365, altijd]
}

/// Dictaten gaan verzegeld de kluis in, ook als die op slot is. Lezen kan pas na ontgrendelen.
public enum Dictaatbus {
    static let info = Data("gesprekken/dictaat/1".utf8), soort = "gspd"
    public static func leverIn(_ d: Dictaat, plek: Plek, openbaar: Data) throws {
        guard Postvak.veilig(d.id) else { throw Fout("Een dictaat heeft een onbruikbaar kenmerk.") }
        var s = try HPKE.Sender(recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: openbaar), ciphersuite: Postvak.suite, info: info)
        let ct = try s.seal(JSONEncoder().encode(d), authenticating: Data(d.id.utf8))
        try (s.encapsulatedKey + ct).write(to: plek.postvak.appendingPathComponent(d.id + "." + soort), options: .atomic)
    }
    static func wachtend(_ p: Plek) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: p.postvak, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == soort } }
    static func open(_ u: URL, prive: Curve25519.KeyAgreement.PrivateKey) throws -> Dictaat {
        let b = try Data(contentsOf: u), id = u.deletingPathExtension().lastPathComponent
        guard b.count > 48 else { throw Fout("Een dictaat is beschadigd.") }
        var r = try HPKE.Recipient(privateKey: prive, ciphersuite: Postvak.suite, info: info, encapsulatedKey: Data(b.prefix(32)))
        let d = try JSONDecoder().decode(Dictaat.self, from: r.open(Data(b.dropFirst(32)), authenticating: Data(id.utf8)))
        guard d.id == id else { throw Fout("kenmerk") }
        return d
    }
    /// Ook met een kluis op slot verdwijnt wat over de termijn is.
    public static func ruimOp(_ p: Plek, dagen: Int, nu: Date = .now) {
        guard dagen >= 0 else { return }
        for u in wachtend(p) { if let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d < nu.addingTimeInterval(-Double(dagen) * 86400) { try? FileManager.default.removeItem(at: u) } }
    }
}

/// De woordenlijst voor als de kluis op slot is. Versleuteld met een sleutel uit de beveiligde chip: alleen deze Mac kan hem lezen, en er staan alleen de woorden in.
public enum Woordkopie {
    private struct Slot: Codable { var sleutel: Data, kop: Data, ct: Data }
    private static let soort = HPKE.Ciphersuite(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256), info = Data("gesprekken/woorden/1".utf8)
    private static func bestand(_ p: Plek) -> URL { p.map.appendingPathComponent("woorden.slot") }
    public static func schrijf(_ w: [Woordregel], _ p: Plek) throws {
        guard !w.isEmpty else { try? FileManager.default.removeItem(at: bestand(p)); return }
        guard SecureEnclave.isAvailable else { return }
        var f: Unmanaged<CFError>?
        guard let recht = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, &f) else { throw Fout("De woordenlijst kan niet worden klaargezet.") }
        let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: recht)
        var z = try HPKE.Sender(recipientKey: k.publicKey, ciphersuite: soort, info: info); let ct = try z.seal(JSONEncoder().encode(w))
        try JSONEncoder().encode(Slot(sleutel: k.dataRepresentation, kop: z.encapsulatedKey, ct: ct)).write(to: bestand(p), options: .atomic)
    }
    public static func lees(_ p: Plek) -> [Woordregel] {
        guard let d = try? Data(contentsOf: bestand(p)), let s = try? JSONDecoder().decode(Slot.self, from: d), let k = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: s.sleutel),
              var o = try? HPKE.Recipient(privateKey: k, ciphersuite: soort, info: info, encapsulatedKey: s.kop), let m = try? o.open(s.ct) else { return [] }
        return (try? JSONDecoder().decode([Woordregel].self, from: m)) ?? []
    }
}

extension Archief {
    // MARK: Dictaten

    /// Zet klaargelegde dictaten in de kluis en haalt weg wat over de termijn is. Overgenomen dictaten blijven tot je ze zelf verwijdert.
    @discardableResult public func verwerkDictaten(dagen: Int, nu: Date = .now) -> Int {
        Dictaatbus.ruimOp(plek, dagen: dagen, nu: nu); var n = 0
        for u in Dictaatbus.wachtend(plek) { if let d = try? opentDictaat(u), (try? voegToe([d])) != nil { try? FileManager.default.removeItem(at: u); n += 1 } }
        if dagen >= 0 { try? db.uitvoeren("DELETE FROM dictaat WHERE bron = 'zelf' AND op < ?", [.real(nu.timeIntervalSince1970 - Double(dagen) * 86400)]) }
        return n
    }
    /// Wat er al is of wat je eerder verwijderde, komt niet nog een keer. Geeft terug hoeveel erbij kwamen.
    @discardableResult public func voegToe(_ l: [Dictaat]) throws -> Int {
        try db.transactie {
            var n = 0
            for d in l where try db.rijen("SELECT 1 FROM dictaat WHERE id = ? UNION ALL SELECT 1 FROM weg WHERE bron = 'dictaat' AND bron_id = ?", [.tekst(d.id), .tekst(d.id)]).isEmpty {
                try db.uitvoeren("INSERT INTO dictaat (id, op, duur, tekst, gehoord, app, bron) VALUES (?,?,?,?,?,?,?)", [.tekst(d.id), .real(d.op.timeIntervalSince1970), .real(d.duur), .tekst(d.tekst), .tekst(d.gehoord), .tekst(d.app), .tekst(d.bron)]); n += 1
            }
            return n
        }
    }
    public func dictaten() throws -> [Dictaat] {
        try db.rijen("SELECT * FROM dictaat ORDER BY op DESC, id").map { .init(id: $0.tekst("id"), op: Date(timeIntervalSince1970: $0.real("op")), duur: $0.real("duur"), tekst: $0.tekst("tekst"), gehoord: $0.tekst("gehoord"), app: $0.tekst("app"), bron: $0.tekst("bron")) }
    }
    public func verbeter(dictaat id: String, _ t: String) throws { let t = t.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { try db.uitvoeren("UPDATE dictaat SET tekst = ? WHERE id = ?", [.tekst(t), .tekst(id)]) } }
    public func wis(dictaten ids: [String]) throws {
        try db.transactie { for i in ids { try db.uitvoeren("INSERT OR IGNORE INTO weg (bron, bron_id) SELECT 'dictaat', id FROM dictaat WHERE id = ? AND bron <> 'zelf'", [.tekst(i)]); try db.uitvoeren("DELETE FROM dictaat WHERE id = ?", [.tekst(i)]) } }
    }

    /// Ongedaan maken van verwijderen.
    public func zetTerug(dictaten l: [Dictaat]) throws { for d in l { try db.uitvoeren("DELETE FROM weg WHERE bron = 'dictaat' AND bron_id = ?", [.tekst(d.id)]) }; try voegToe(l) }

    // MARK: Woordenlijst

    public func woorden() throws -> [Woordregel] {
        try db.rijen("SELECT * FROM woord ORDER BY woord COLLATE NOCASE").map { .init(id: $0.int("id"), woord: $0.tekst("woord"), anders: lijst($0.tekst("anders")), blok: $0.bool("blok"), bron: $0.tekst("bron")) }
    }
    /// Nieuw, of gewijzigd als het al in de lijst stond. Dezelfde naam in een andere schrijfwijze is één regel.
    @discardableResult public func zet(_ r: Woordregel) throws -> Int {
        let w = r.woord.trimmingCharacters(in: .whitespacesAndNewlines); guard !w.isEmpty else { throw Fout("Vul een woord in.") }
        guard w.count <= (r.blok ? 4000 : 80) else { throw Fout("Dit is te lang voor de woordenlijst.") }
        let anders = r.anders.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0 != w }.zonderDubbel()
        if r.blok, anders.isEmpty { throw Fout("Vul in wat je zegt om dit tekstblok te krijgen.") }
        return try db.transactie {
            let er = try db.rijen("SELECT id, anders FROM woord WHERE lower(woord) = lower(?) AND blok = ? AND id <> ?", [.tekst(w), .int(r.blok ? 1 : 0), .int(Int64(r.id))]).first
            if r.id != 0 {
                if let er { try db.uitvoeren("DELETE FROM woord WHERE id = ?", [.int(Int64(er.int("id")))]) }
                try db.uitvoeren("UPDATE woord SET woord = ?, anders = ?, blok = ? WHERE id = ?", [.tekst(w), .tekst(json(anders)), .int(r.blok ? 1 : 0), .int(Int64(r.id))]); return r.id
            }
            if let er { let i = er.int("id"); try db.uitvoeren("UPDATE woord SET woord = ?, anders = ? WHERE id = ?", [.tekst(w), .tekst(json((lijst(er.tekst("anders")) + anders).zonderDubbel())), .int(Int64(i))]); return i }
            try db.uitvoeren("INSERT INTO woord (woord, anders, blok, bron, gemaakt) VALUES (?,?,?,?,?)", [.tekst(w), .tekst(json(anders)), .int(r.blok ? 1 : 0), .tekst(r.bron), .real(Date().timeIntervalSince1970)])
            return Int(try laatsteId())
        }
    }
    public func wis(woord id: Int) throws { try db.uitvoeren("DELETE FROM woord WHERE id = ?", [.int(Int64(id))]) }
}

private extension Array where Element == String {
    /// Hoofdletters tellen niet mee: wat verstaan wordt, wordt ook zonder hoofdletters vergeleken.
    func zonderDubbel() -> [String] { var gehad = Set<String>(); return filter { gehad.insert($0.lowercased()).inserted } }
}
