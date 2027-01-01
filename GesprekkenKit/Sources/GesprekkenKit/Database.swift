import Foundation
import SQLCipher

/// Een waarde uit SQLite.
public enum SQLWaarde: Sendable, Hashable {
    case null, int(Int64), real(Double), tekst(String), blob(Data)
}

public typealias Rij = [String: SQLWaarde]

extension Dictionary where Key == String, Value == SQLWaarde {
    public func int(_ k: String) -> Int { if case .int(let v) = self[k] { return Int(v) }; return 0 }
    public func intOfNil(_ k: String) -> Int? { if case .int(let v) = self[k] { return Int(v) }; return nil }
    public func tekst(_ k: String) -> String { tekstOfNil(k) ?? "" }
    public func tekstOfNil(_ k: String) -> String? {
        switch self[k] { case .tekst(let v): return v; case .int(let v): return String(v); default: return nil }
    }
    public func real(_ k: String) -> Double { switch self[k] { case .real(let v): v; case .int(let v): Double(v); default: 0 } }
    public func realOfNil(_ k: String) -> Double? { switch self[k] { case .real(let v): v; case .int(let v): Double(v); default: nil } }
    public func blob(_ k: String) -> Data? { if case .blob(let v) = self[k] { return v }; return nil }
    public func bool(_ k: String) -> Bool { int(k) != 0 }
}

/// Dunne laag over de SQLCipher C-API: openen met de mastersleutel (zoals vault.rs), lezen en schrijven.
public final class Database: @unchecked Sendable {
    private var db: OpaquePointer?
    private let slot = NSRecursiveLock()

    /// Opent de database met een sleutel van 32 bytes. `aanmaken` alleen bij een nieuwe kluis.
    public init(pad: URL, sleutel: Data, aanmaken: Bool = false) throws {
        let vlaggen = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (aanmaken ? SQLITE_OPEN_CREATE : 0)
        guard sqlite3_open_v2(pad.path, &db, vlaggen, nil) == SQLITE_OK else {
            let fout = db.map { String(cString: sqlite3_errmsg($0)) } ?? "onbekend"
            sqlite3_close(db); db = nil
            throw Fout("Database openen mislukt: \(fout)")
        }
        let hex = sleutel.map { String(format: "%02x", $0) }.joined()
        try uitvoeren("PRAGMA key = \"x'\(hex)'\"")
        guard (try? rijen("SELECT count(*) AS n FROM sqlite_master")) != nil else {
            throw Fout("De kluis kon niet worden ontsleuteld.")
        }
        // Tijdelijke gegevens nooit onversleuteld op schijf.
        try uitvoeren("PRAGMA temp_store = MEMORY")
        try uitvoeren("PRAGMA foreign_keys = ON")
    }

    deinit { sqlite3_close_v2(db) }

    public func schemaversie() throws -> Int { try rijen("PRAGMA user_version").first?.int("user_version") ?? 0 }

    /// Alles of niets.
    public func transactie<T>(_ werk: () throws -> T) throws -> T {
        // Het slot blijft dicht tot het einde, zodat een andere draad er niets tussen zet.
        slot.lock(); defer { slot.unlock() }
        try uitvoeren("BEGIN IMMEDIATE")
        do { let r = try werk(); try uitvoeren("COMMIT"); return r }
        catch { try? uitvoeren("ROLLBACK"); throw error }
    }

    public func laatsteId() -> Int { slot.lock(); defer { slot.unlock() }; return Int(sqlite3_last_insert_rowid(db)) }

    public func uitvoeren(_ sql: String, _ params: [SQLWaarde] = []) throws {
        _ = try rijen(sql, params)
    }

    public func rijen(_ sql: String, _ params: [SQLWaarde] = []) throws -> [Rij] {
        slot.lock(); defer { slot.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw fout() }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, p) in params.enumerated() {
            let n = Int32(i + 1)
            switch p {
            case .null: sqlite3_bind_null(st, n)
            case .int(let v): sqlite3_bind_int64(st, n, v)
            case .real(let v): sqlite3_bind_double(st, n, v)
            case .tekst(let v): sqlite3_bind_text(st, n, v, -1, transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(st, n, $0.baseAddress, Int32(v.count), transient) }
            }
        }
        var uit: [Rij] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw fout() }
            var rij: Rij = [:]
            for k in 0..<sqlite3_column_count(st) {
                let naam = String(cString: sqlite3_column_name(st, k))
                switch sqlite3_column_type(st, k) {
                case SQLITE_INTEGER: rij[naam] = .int(sqlite3_column_int64(st, k))
                case SQLITE_FLOAT: rij[naam] = .real(sqlite3_column_double(st, k))
                case SQLITE_TEXT: rij[naam] = .tekst(String(cString: sqlite3_column_text(st, k)))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(st, k))
                    rij[naam] = .blob(n > 0 ? Data(bytes: sqlite3_column_blob(st, k), count: n) : Data())
                default: rij[naam] = .null
                }
            }
            uit.append(rij)
        }
        return uit
    }

    private func fout() -> Fout { Fout("Databasefout: \(String(cString: sqlite3_errmsg(db)))") }
}
