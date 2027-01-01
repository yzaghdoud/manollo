import Foundation

enum Schema {
    static let versie = 9

    static func bijwerken(_ db: Database) throws {
        let nu = try db.rijen("PRAGMA user_version").first?.int("user_version") ?? 0
        guard nu <= versie else { throw Fout("Deze kluis is gemaakt met een nieuwere versie van Manollo.") }
        guard nu < versie else { return }
        try db.transactie {
            if nu < 1 { for s in v1 { try db.uitvoeren(s) } }
            // Wie Krisp als spreker aanwees, voor als je een alinea aan iemand anders toewijst.
            if nu < 2 { try db.uitvoeren("ALTER TABLE alinea ADD COLUMN spreker_bron INTEGER") }
            // Stemafdrukken. Zonder vector: er was te weinig spraak.
            if nu < 3 {
                try db.uitvoeren("CREATE TABLE stem (spreker INTEGER PRIMARY KEY REFERENCES spreker(id) ON DELETE CASCADE, vector BLOB, seconden REAL NOT NULL, model TEXT NOT NULL)")
                try db.uitvoeren("CREATE TABLE stem_nee (spreker INTEGER NOT NULL REFERENCES spreker(id) ON DELETE CASCADE, naam TEXT NOT NULL, PRIMARY KEY (spreker, naam))")
            }
            if nu < 4 {
                for s in ["ALTER TABLE gesprek ADD COLUMN verwijderd REAL", "ALTER TABLE gesprek ADD COLUMN nagekeken INTEGER NOT NULL DEFAULT 1", "ALTER TABLE gesprek ADD COLUMN geordend INTEGER NOT NULL DEFAULT 0",
                          "ALTER TABLE gesprek_map ADD COLUMN auto INTEGER NOT NULL DEFAULT 0", "ALTER TABLE map ADD COLUMN verwijderd INTEGER NOT NULL DEFAULT 0",
                          // Definitief gewist: niet opnieuw ophalen.
                          "CREATE TABLE weg (bron TEXT NOT NULL, bron_id TEXT NOT NULL, PRIMARY KEY (bron, bron_id))"] { try db.uitvoeren(s) }
            }
            // Andere versies van het transcript. `stand` is hoe het was toen je naar een andere versie wisselde, met je verbeteringen.
            if nu < 5 { try db.uitvoeren("CREATE TABLE uitschrift (id INTEGER PRIMARY KEY, gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, model TEXT NOT NULL, gemaakt REAL NOT NULL, rekentijd REAL NOT NULL DEFAULT 0, stukken TEXT NOT NULL DEFAULT '[]', stand TEXT, actief INTEGER NOT NULL DEFAULT 0, UNIQUE (gesprek, model))") }
            // Samenvatting van de Mac zelf, en of je dit gesprek nog moet nakijken.
            if nu < 6 { for s in ["ALTER TABLE gesprek ADD COLUMN samenvatting TEXT NOT NULL DEFAULT ''", "ALTER TABLE gesprek ADD COLUMN controle INTEGER NOT NULL DEFAULT 0", "UPDATE gesprek SET controle = 1 WHERE bron = 'opname'"] { try db.uitvoeren(s) } }
            // Wat Claude wijzigde, met de oude en de nieuwe waarde. Stand: 0 geldt, 1 teruggedraaid, 2 gebleven omdat jij het daarna zelf wijzigde.
            if nu < 7 { try db.uitvoeren("CREATE TABLE IF NOT EXISTS claude_wijziging (id INTEGER PRIMARY KEY, reeks INTEGER NOT NULL, naam TEXT NOT NULL, op REAL NOT NULL, soort TEXT NOT NULL, doel TEXT NOT NULL, oud TEXT NOT NULL, nieuw TEXT NOT NULL, toon_oud TEXT NOT NULL, toon_nieuw TEXT NOT NULL, stand INTEGER NOT NULL DEFAULT 0)") }
            // Dictaten en de woordenlijst. Dagen met dictaten uit Wispr Flow stonden eerst tussen de overleggen.
            if nu < 8 {
                try db.uitvoeren("CREATE TABLE IF NOT EXISTS dictaat (id TEXT PRIMARY KEY, op REAL NOT NULL, duur REAL NOT NULL DEFAULT 0, tekst TEXT NOT NULL, gehoord TEXT NOT NULL DEFAULT '', app TEXT NOT NULL DEFAULT '', bron TEXT NOT NULL)")
                try db.uitvoeren("CREATE INDEX IF NOT EXISTS dictaat_op ON dictaat (op DESC)")
                try db.uitvoeren("CREATE TABLE IF NOT EXISTS woord (id INTEGER PRIMARY KEY, woord TEXT NOT NULL, anders TEXT NOT NULL DEFAULT '[]', blok INTEGER NOT NULL DEFAULT 0, bron TEXT NOT NULL, gemaakt REAL NOT NULL)")
                for g in try db.rijen("SELECT id, start FROM gesprek g WHERE bron = 'wispr' AND bron_id LIKE 'wispr-dictaat-%' AND verwijderd IS NULL AND audio_bestand IS NULL AND notities = '' AND eigen_notities = '' AND NOT EXISTS (SELECT 1 FROM actie a WHERE a.gesprek = g.id)") {
                    let id = SQLWaarde.tekst(g.tekst("id"))
                    for a in try db.rijen("SELECT start, tekst, origineel FROM alinea WHERE gesprek = ?", [id]) {
                        let op = Date(timeIntervalSince1970: g.real("start") + a.real("start")), oud = a.tekstOfNil("origineel") ?? a.tekst("tekst")
                        try db.uitvoeren("INSERT OR IGNORE INTO dictaat (id, op, tekst, gehoord, bron) VALUES (?,?,?,?,'wispr')", [.tekst(Wispr.kenmerk(op, oud)), .real(op.timeIntervalSince1970), .tekst(a.tekst("tekst")), .tekst(oud)])
                    }
                    try db.uitvoeren("DELETE FROM zoek WHERE gesprek = ?", [id]); try db.uitvoeren("DELETE FROM alinea WHERE gesprek = ?", [id]); try db.uitvoeren("DELETE FROM gesprek WHERE id = ?", [id])
                }
            }
            // De notule van Claude staat los van je eigen notities. Bij een wijziging staat ook bij welk gesprek hij hoort.
            if nu < 9 {
                for (t, k, s) in [("gesprek", "notule", "TEXT NOT NULL DEFAULT ''"), ("actie", "claude", "INTEGER NOT NULL DEFAULT 0"), ("claude_wijziging", "gesprek", "TEXT"), ("claude_wijziging", "wat", "TEXT")]
                    where try !db.rijen("PRAGMA table_info(\(t))").contains(where: { $0.tekst("name") == k }) { try db.uitvoeren("ALTER TABLE \(t) ADD COLUMN \(k) \(s)") }
                try db.uitvoeren("UPDATE claude_wijziging SET gesprek = doel WHERE soort = 'plaats' AND gesprek IS NULL")
            }
            try db.uitvoeren("PRAGMA user_version = \(versie)")
        }
    }

    private static let v1 = [
        "CREATE TABLE instelling (sleutel TEXT PRIMARY KEY, waarde)",
        """
        CREATE TABLE gesprek (
          id TEXT PRIMARY KEY, bron TEXT NOT NULL, bron_id TEXT NOT NULL, titel TEXT NOT NULL,
          start REAL NOT NULL, einde REAL, duur REAL NOT NULL DEFAULT 0, url TEXT, eigenaar TEXT,
          aanwezigen TEXT NOT NULL DEFAULT '[]', notities TEXT NOT NULL DEFAULT '', eigen_notities TEXT NOT NULL DEFAULT '',
          kernpunten TEXT NOT NULL DEFAULT '[]', meldingen TEXT NOT NULL DEFAULT '[]', ruw TEXT NOT NULL DEFAULT '',
          audio_bestand TEXT, audio_sleutel BLOB, audio_uti TEXT, audio_lengte INTEGER, audio_duur REAL,
          toegevoegd REAL NOT NULL, UNIQUE (bron, bron_id))
        """,
        "CREATE INDEX gesprek_start ON gesprek (start DESC)",
        "CREATE TABLE spreker (id INTEGER PRIMARY KEY, gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, label TEXT NOT NULL, naam TEXT NOT NULL, volgorde INTEGER NOT NULL, UNIQUE (gesprek, label))",
        "CREATE TABLE alinea (id INTEGER PRIMARY KEY, gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, volgorde INTEGER NOT NULL, start REAL NOT NULL, spreker INTEGER REFERENCES spreker(id), tekst TEXT NOT NULL, origineel TEXT)",
        "CREATE INDEX alinea_gesprek ON alinea (gesprek, volgorde)",
        "CREATE TABLE actie (id INTEGER PRIMARY KEY, gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, bron_id TEXT, volgorde INTEGER NOT NULL, titel TEXT NOT NULL, eigenaar TEXT, klaar INTEGER NOT NULL DEFAULT 0)",
        "CREATE INDEX actie_gesprek ON actie (gesprek, volgorde)",
        "CREATE TABLE map (id INTEGER PRIMARY KEY, bron_id TEXT UNIQUE, naam TEXT NOT NULL)",
        "CREATE TABLE gesprek_map (gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, map INTEGER NOT NULL REFERENCES map(id) ON DELETE CASCADE, PRIMARY KEY (gesprek, map))",
        "CREATE TABLE gesprek_tag (gesprek TEXT NOT NULL REFERENCES gesprek(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY (gesprek, tag))",
        "CREATE VIRTUAL TABLE zoek USING fts5 (tekst, gesprek UNINDEXED, soort UNINDEXED, alinea UNINDEXED, tokenize = 'unicode61 remove_diacritics 2')",
    ]
}
