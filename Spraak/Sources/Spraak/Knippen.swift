import Foundation

/// Waar de opname wordt geknipt en wie welk woord zei. Alleen rekenwerk, dus te testen zonder model.
public enum Knippen {
    /// Modellen worden slechter boven de 30 à 40 seconden per keer (zo doet Handy het ook).
    static let doel = 28.0, meest = 34.0, rand = 0.3

    /// Stukken waarin iemand praat, zonder gaten van meer dan een halve seconde.
    static func spraak(_ b: [Beurt], duur: Double) -> [(start: Double, eind: Double)] {
        var uit: [(start: Double, eind: Double)] = []
        for x in b.sorted(by: { $0.start < $1.start }) where x.eind > x.start {
            let s = max(0, x.start - rand), e = min(duur, x.eind + rand)
            if let l = uit.last, s <= l.eind + 0.5 { uit[uit.count - 1].eind = max(l.eind, e) } else { uit.append((s, e)) }
        }
        return uit
    }

    /// `perBeurt`: knip ook bij elke wisseling van spreker. Sommige modellen slaan anders de tweede spreker over.
    static func blokken(_ b: [Beurt], duur: Double, perBeurt: Bool = false) -> [(start: Double, eind: Double)] {
        perBeurt ? beurtblokken(b, duur: duur) : tijdblokken(b, duur: duur)
    }
    private static func beurtblokken(_ b: [Beurt], duur: Double) -> [(start: Double, eind: Double)] {
        var g: [(start: Double, eind: Double, wie: Int)] = []
        for x in b.sorted(by: { $0.start < $1.start }) where x.eind > x.start {
            // Dezelfde spreker gaat door, of twee praten door elkaar: dan is er geen goede plek om te knippen.
            if let l = g.last, x.start < l.eind + (l.wie == x.spreker ? 1 : -0.3), max(l.eind, x.eind) - l.start <= 12 { g[g.count - 1].eind = max(l.eind, x.eind); if x.eind > l.eind { g[g.count - 1].wie = x.spreker } }
            else { g.append((max(x.start, g.last?.eind ?? 0), x.eind, x.spreker)) }
        }
        var uit: [(start: Double, eind: Double)] = []
        for (i, x) in g.enumerated() where x.eind > x.start {
            // Wat lucht eromheen, maar nooit over de buren heen: dan zou een woord dubbel komen.
            let voor = i > 0 ? (g[i - 1].eind + x.start) / 2 : 0, na = i + 1 < g.count ? (x.eind + max(x.eind, g[i + 1].start)) / 2 : duur
            var p = max(voor, x.start - rand); let e = min(na, x.eind + rand)
            while e - p > 16 { uit.append((p, p + 12)); p += 12 }
            uit.append((p, e))
        }
        return uit
    }

    private static func tijdblokken(_ b: [Beurt], duur: Double) -> [(start: Double, eind: Double)] {
        var uit: [(start: Double, eind: Double)] = []
        // Begin van elke beurt: daar mag ook geknipt worden als er geen pauze is.
        let wissels = b.flatMap { [$0.start, $0.eind] }.sorted()
        for s in spraak(b, duur: duur) {
            var p = s.start
            if let l = uit.last, s.start - l.eind < 2, s.eind - l.start <= doel { uit[uit.count - 1].eind = s.eind; continue }
            while s.eind - p > meest {
                let k = wissels.last { $0 > p + doel / 2 && $0 <= p + meest } ?? p + doel
                uit.append((p, k)); p = k
            }
            uit.append((p, s.eind))
        }
        return uit
    }

    /// Bij elk woord de spreker, en daarna alinea's per beurt.
    public static func stukken(_ w: [Woord], _ b: [Beurt]) -> [Stuk] {
        guard !w.isEmpty else { return [] }
        let b = b.sorted { $0.start < $1.start }
        var wie = [Int](repeating: 0, count: w.count), vorig = 0
        for (i, x) in w.enumerated() {
            var over: [Int: Double] = [:]
            for t in b { if t.start >= x.eind { break }; let o = min(t.eind, x.eind) - max(t.start, x.start); if o > 0 { over[t.spreker, default: 0] += o } }
            if let m = over.values.max() {
                // Praten er twee tegelijk, dan houdt wie al bezig was het woord.
                vorig = (over[vorig] ?? 0) >= m * 0.9 ? vorig : over.filter { $0.value == m }.keys.min()!
            } else if let d = b.min(by: { afstand($0, x) < afstand($1, x) }), afstand(d, x) < 1 { vorig = d.spreker }
            wie[i] = vorig
        }
        // Een of twee woorden van een ander midden in een zin is vrijwel altijd een tel te vroeg of te laat.
        var i = 0
        while i < wie.count {
            var e = i + 1; while e < wie.count, wie[e] == wie[i] { e += 1 }
            if i > 0, e < wie.count, wie[i - 1] == wie[e], e - i <= 2, w[e - 1].eind - w[i].start < 0.6, !zinseinde(w[i - 1].tekst) { for k in i..<e { wie[k] = wie[i - 1] } }
            i = e
        }
        // Begint een beurt met het staartje van de vorige zin, dan hoort dat bij de vorige spreker.
        for i in 1..<max(1, wie.count) where wie[i] != wie[i - 1] && !zinseinde(w[i - 1].tekst) && zinseinde(w[i].tekst) && w[i].start - w[i - 1].eind < 0.3 && i + 1 < wie.count && wie[i + 1] == wie[i] { wie[i] = wie[i - 1] }
        var uit: [Stuk] = []
        for (i, x) in w.enumerated() {
            if let l = uit.last, l.spreker == wie[i], x.start - l.eind < 4, !(zinseinde(l.tekst) && (l.tekst.count > 450 || x.start - l.eind > 1.5 && l.tekst.count > 200)) {
                uit[uit.count - 1].tekst += " " + x.tekst; uit[uit.count - 1].eind = max(l.eind, x.eind); uit[uit.count - 1].tijden.append(rond(x.start))
            } else { uit.append(Stuk(x.start, x.eind, wie[i], x.tekst, tijden: [rond(x.start)])) }
        }
        return uit
    }
    private static func rond(_ t: Double) -> Double { (t * 100).rounded() / 100 }
    private static func afstand(_ b: Beurt, _ w: Woord) -> Double { max(0, max(b.start - w.eind, w.start - b.eind)) }
    static func zinseinde(_ s: String) -> Bool { s.last.map { ".?!…".contains($0) } ?? false }
}

/// Hoeveel twee teksten verschillen, in woorden. Leestekens en hoofdletters tellen niet mee.
public enum Verschil {
    public static func woorden(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "nl")).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
    /// Deel van de woorden van `a` dat in `b` anders, weg of erbij is.
    public static func deel(_ a: String, _ b: String) -> Double {
        var nr: [String: Int] = [:]
        func id(_ s: String) -> Int { if let n = nr[s] { return n }; nr[s] = nr.count; return nr.count - 1 }
        let x = woorden(a).map(id), y = woorden(b).map(id)
        guard !x.isEmpty else { return y.isEmpty ? 0 : 1 }
        var v = Array(0...y.count), n = v
        for i in x.indices {
            n[0] = i + 1
            let w = x[i]
            v.withUnsafeBufferPointer { v in n.withUnsafeMutableBufferPointer { n in y.withUnsafeBufferPointer { y in
                for j in 0..<y.count { n[j + 1] = min(v[j + 1] + 1, n[j] + 1, v[j] + (w == y[j] ? 0 : 1)) }
            } } }
            swap(&v, &n)
        }
        return Double(v[y.count]) / Double(x.count)
    }
}

/// Zet versies van hetzelfde gesprek naast elkaar, in passages van ongeveer twintig seconden.
public struct Vergelijking: Sendable {
    public struct Deel: Hashable, Sendable { public let tekst: String, anders: Bool }
    public struct Passage: Identifiable, Sendable { public let id: Int, start: Double, eind: Double, cellen: [[Deel]] }
    public let passages: [Passage]
    /// Per versie hoeveel woorden anders zijn dan in de eerste.
    public let verschil: [Double]

    /// Elke versie is een rij woorden met hun begintijd. De eerste versie bepaalt de indeling.
    public init(_ versies: [[Woord]], duur: Double) {
        guard let b = versies.first, !b.isEmpty else { passages = []; verschil = []; return }
        let norm = versies.map { $0.map { Verschil.woorden($0.tekst).joined() } }
        var knip = [0]
        for i in 1..<b.count where b[i].start - b[knip.last!].start > 40 || b[i].start - b[knip.last!].start > 15 && Knippen.zinseinde(b[i - 1].tekst) { knip.append(i) }
        let grenzen = versies.indices.map { v -> [Int] in
            if v == 0 { return knip + [b.count] }
            var uit = [0], k = 0
            for i in knip.dropFirst() {
                while k < versies[v].count, versies[v][k].start < b[i].start - 12 { k += 1 }
                // Het moment klopt op een paar seconden; de woorden eromheen wijzen de juiste plek aan.
                var beste = (0, Double.infinity, uit.last!), j = k
                while j < versies[v].count, versies[v][j].start <= b[i].start + 12 {
                    var n = 0
                    for d in -5..<5 where i + d >= 0 && i + d < b.count && j + d >= 0 && j + d < versies[v].count && !norm[0][i + d].isEmpty && norm[0][i + d] == norm[v][j + d] { n += 1 }
                    if n < 3 { n = 0 }
                    let t = abs(versies[v][j].start - b[i].start)
                    if n > beste.0 || n == beste.0 && t < beste.1 { beste = (n, t, j) }
                    j += 1
                }
                if beste.1 == .infinity { beste.2 = k }
                uit.append(max(uit.last!, beste.2))
            }
            return uit + [versies[v].count]
        }
        passages = knip.indices.map { r in
            let basis = Array(norm[0][grenzen[0][r]..<grenzen[0][r + 1]])
            return Passage(id: r, start: b[knip[r]].start, eind: r + 1 < knip.count ? b[knip[r + 1]].start : max(duur, b[knip[r]].start + 1), cellen: versies.indices.map { v in
                let x = grenzen[v][r]..<grenzen[v][r + 1], gelijk = v == 0 ? Set(x) : Self.gelijk(basis, Array(norm[v][x]), vanaf: x.lowerBound)
                var uit: [Deel] = []
                for i in x {
                    let anders = !gelijk.contains(i) && !norm[v][i].isEmpty
                    if let l = uit.last, l.anders == anders { uit[uit.count - 1] = Deel(tekst: l.tekst + " " + versies[v][i].tekst, anders: anders) } else { uit.append(Deel(tekst: versies[v][i].tekst, anders: anders)) }
                }
                return uit
            })
        }
        let teksten = versies.map { $0.map(\.tekst).joined(separator: " ") }
        verschil = teksten.map { Verschil.deel(teksten[0], $0) }
    }

    /// De woorden van `y` die in dezelfde volgorde ook in `x` staan.
    private static func gelijk(_ x: [String], _ y: [String], vanaf: Int) -> Set<Int> {
        var t = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) { for j in stride(from: y.count - 1, through: 0, by: -1) { t[i][j] = x[i] == y[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1]) } }
        var uit = Set<Int>(), i = 0, j = 0
        while i < x.count, j < y.count { if x[i] == y[j] { uit.insert(vanaf + j); i += 1; j += 1 } else if t[i + 1][j] >= t[i][j + 1] { i += 1 } else { j += 1 } }
        return uit
    }
}
