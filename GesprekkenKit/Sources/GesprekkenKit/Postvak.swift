import Foundation
import CryptoKit

/// De brievenbus van de kluis. Inleveren kan met de openbare sleutel; openen alleen met een ontgrendelde kluis (HPKE, X25519).
public enum Postvak {
    static let suite = Zegel.suite, info = Zegel.info
    public static func veilig(_ id: String) -> Bool { Zegel.veilig(id) }

    public static func leverIn(_ p: Pakket, plek: Plek, openbaar: Data) throws { try leverIn(p, plek: plek, openbaar: openbaar, soort: "gsp") }
    static func leverIn(_ p: Pakket, plek: Plek, openbaar: Data, soort: String) throws {
        try Zegel.maak(p, openbaar: openbaar).write(to: plek.postvak.appendingPathComponent(p.bronId + "." + soort), options: .atomic)
    }

    public static func wachtend(_ plek: Plek) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: plek.postvak, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "gsp" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func open(_ url: URL, prive: Curve25519.KeyAgreement.PrivateKey) throws -> Pakket {
        let d = try Data(contentsOf: url), id = url.deletingPathExtension().lastPathComponent
        guard d.count > 48 else { throw Fout("Een ingeleverd gesprek is beschadigd.") }
        do {
            var r = try HPKE.Recipient(privateKey: prive, ciphersuite: suite, info: info, encapsulatedKey: Data(d.prefix(32)))
            let p = try JSONDecoder().decode(Pakket.self, from: r.open(Data(d.dropFirst(32)), authenticating: Data(id.utf8)))
            guard p.bronId == id else { throw Fout("kenmerk") }
            return p
        } catch { throw Fout("Een ingeleverd gesprek kon niet worden geopend.") }
    }
}

/// De aanmelding bij een bron, verzegeld naast de kluis. Bewaren kan altijd; teruglezen alleen met een open kluis.
public enum Aanmeldbewijs {
    static let info = Data("gesprekken/aanmelding/1".utf8)
    static func url(_ bron: String, _ plek: Plek) -> URL { plek.map.appendingPathComponent("aanmelding-\(bron).slot") }
    public static func bewaar(_ d: Data, bron: String, plek: Plek) throws {
        guard Postvak.veilig(bron) else { throw Fout("Onbekende bron.") }
        var s = try HPKE.Sender(recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: KluisMeta.openbaar(plek)), ciphersuite: Postvak.suite, info: info)
        let ct = try s.seal(d, authenticating: Data(bron.utf8)); try (s.encapsulatedKey + ct).write(to: url(bron, plek), options: .atomic)
    }
    public static func bestaat(_ bron: String, _ plek: Plek) -> Bool { FileManager.default.fileExists(atPath: url(bron, plek).path) }
    public static func wis(_ bron: String, _ plek: Plek) { try? FileManager.default.removeItem(at: url(bron, plek)) }
    static func open(_ bron: String, _ plek: Plek, prive: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        let d = try Data(contentsOf: url(bron, plek)); guard d.count > 48 else { throw Fout("De aanmelding is beschadigd. Verbind opnieuw.") }
        do { var r = try HPKE.Recipient(privateKey: prive, ciphersuite: Postvak.suite, info: info, encapsulatedKey: Data(d.prefix(32))); return try r.open(Data(d.dropFirst(32)), authenticating: Data(bron.utf8)) }
        catch { throw Fout("De aanmelding is niet te lezen. Verbind opnieuw.") }
    }
}
