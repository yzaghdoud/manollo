import Foundation

/// Een naam, afkorting of vakterm die altijd zo geschreven moet worden.
public struct Woordregel: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var woord: String
    /// Hoe het spraakmodel dit eerder verstond. Dat wordt altijd vervangen.
    public var anders: [String]
    /// Een tekstblok: `anders` is wat je zegt, `woord` wat er komt te staan. Alleen bij dicteren.
    public var blok: Bool
    public var bron: String
    public init(id: Int = 0, woord: String, anders: [String] = [], blok: Bool = false, bron: String = "zelf") { self.id = id; self.woord = woord; self.anders = anders; self.blok = blok; self.bron = bron }
}

/// Zet namen en termen recht in wat het spraakmodel verstond. Alleen wat sterk lijkt op een woord uit de lijst verandert; gewone woorden blijven staan.
public struct Woordenlijst: Sendable {
    public struct Vervanging: Hashable, Sendable { public let plek: Range<Int>, nieuw: [String] }
    private struct Kandidaat: Sendable { let woord: String, woorden: Int, letters: [Character], klank: [Character], afkorting: Bool }
    private var per: [Character: [Kandidaat]] = [:], geleerd: [String: String] = [:], blokken: [String: String] = [:], langst = 1, langstGeleerd = 1
    public var leeg: Bool { per.isEmpty && geleerd.isEmpty && blokken.isEmpty }

    public init(_ regels: [Woordregel]) {
        for r in regels {
            let w = r.woord.trimmingCharacters(in: .whitespacesAndNewlines); guard !w.isEmpty else { continue }
            for a in r.anders { let l = Self.letters(a); if !l.isEmpty { if r.blok { blokken[l] = w } else { geleerd[l] = w }; langstGeleerd = max(langstGeleerd, a.split(whereSeparator: \.isWhitespace).count) } }
            if r.blok { continue }
            let l = Self.letters(w), n = w.split(whereSeparator: \.isWhitespace).count; guard !l.isEmpty else { continue }
            let hoofd = w.filter(\.isLetter), k = Self.klank(w)
            let c = Kandidaat(woord: w, woorden: n, letters: Array(l), klank: Array(k), afkorting: hoofd.count < 5 || hoofd.filter(\.isUppercase).count * 2 > hoofd.count)
            per[k.first ?? "-", default: []].append(c); if l.first != k.first { per[l.first!, default: []].append(c) }
            langst = max(langst, n)
        }
    }

    static func letters(_ s: String) -> String { String(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }) }
    /// Hoe iets in het Nederlands klinkt, zodat Rijsterveld en Reisterveld hetzelfde zijn.
    static func klank(_ s: String) -> String {
        var t = letters(s)
        for (a, b) in [("uij", "ui"), ("ij", "ei"), ("ouw", "ou"), ("auw", "ou"), ("au", "ou"), ("sch", "sg"), ("ch", "g"), ("gh", "g"), ("ph", "f"), ("th", "t"), ("ck", "k"), ("qu", "kw"), ("q", "k"), ("x", "ks"), ("ce", "se"), ("ci", "si"), ("cy", "si"), ("c", "k"), ("dt", "t"), ("ie", "i"), ("y", "i"), ("z", "s"), ("v", "f")] { t = t.replacingOccurrences(of: a, with: b) }
        if t.hasSuffix("d") { t = t.dropLast() + "t" }
        var uit = ""; for c in t where uit.last != c || c.isNumber { uit.append(c) }
        return uit
    }
    private static func afstand(_ a: [Character], _ b: [Character], hooguit m: Int) -> Int {
        guard abs(a.count - b.count) <= m else { return m + 1 }
        var v = Array(0...b.count)
        for i in a.indices { var s = v[0]; v[0] = i + 1; for j in b.indices { let o = v[j + 1]; v[j + 1] = min(o + 1, v[j] + 1, s + (a[i] == b[j] ? 0 : 1)); s = o }; if v.min()! > m { return m + 1 } }
        return v[b.count]
    }
    private static let voor = CharacterSet(charactersIn: "\"'“”‘’([{«"), na = CharacterSet(charactersIn: "\"'“”‘’)]}».,?!;:…")
    /// Het woord zelf, met wat eraan vastzit.
    private static func pel(_ s: String) -> (String, String, String) {
        let a = s.prefix { $0.unicodeScalars.allSatisfy(voor.contains) }, rest = s.dropFirst(a.count), z = rest.reversed().prefix { $0.unicodeScalars.allSatisfy(na.contains) }.reversed()
        return (String(a), String(rest.dropLast(z.count)), String(z))
    }

    /// `gewoon`: staat dit woord, in kleine letters, in een gewoon woordenboek?
    public func vervangingen(_ w: [String], blokken metBlokken: Bool = false, gewoon: (String) -> Bool) -> [Vervanging] {
        guard !leeg else { return [] }
        let p = w.map(Self.pel), l = p.map { Self.letters($0.1) }
        var uit: [Vervanging] = [], i = 0
        func begint(_ k: Int) -> Bool { k == 0 || p[k - 1].2.contains { ".?!…:".contains($0) } }
        /// Alles in dit stuk is een gewoon woord en staat er niet als naam.
        func alledaags(_ r: Range<Int>) -> Bool {
            r.allSatisfy { k in
                let x = p[k].1; if x.contains(where: \.isNumber) { return false }
                let hoofd = x.filter(\.isUppercase).count
                if hoofd > 1 || (hoofd == 1 && !(begint(k) && x.first!.isUppercase)) { return false }
                return gewoon(x.lowercased())
            }
        }
        buiten: while i < w.count {
            guard !l[i].isEmpty else { i += 1; continue }
            for n in stride(from: min(max(langst + 2, langstGeleerd), w.count - i), to: 0, by: -1) {
                let r = i..<i + n
                // Nooit over een leesteken heen.
                if n > 1, (i..<i + n - 1).contains(where: { !p[$0].2.isEmpty }) || (i + 1..<i + n).contains(where: { !p[$0].0.isEmpty || l[$0].isEmpty }) { continue }
                let samen = l[r].joined(), staat = p[r].map(\.1).joined(separator: " ")
                var nieuw: String?
                if metBlokken, let b = blokken[samen] { nieuw = b } else if let g = geleerd[samen] { nieuw = g } else if let k = kandidaat(samen, staat, n), k != staat, !alledaags(r) { nieuw = k }
                guard var t = nieuw else { if geleerd[samen] == nil, per[samen.first!]?.contains(where: { String($0.letters) == samen && $0.woord == staat }) == true { i += n; continue buiten }; continue }
                if t == staat { i += n; continue buiten }
                // Aan het begin van een zin krijgt een gewone term een hoofdletter.
                if begint(i), p[i].1.first?.isUppercase == true, t.first?.isLowercase == true, !t.dropFirst().contains(where: \.isUppercase) { t = t.prefix(1).uppercased() + t.dropFirst() }
                uit.append(.init(plek: r, nieuw: (p[i].0 + t + p[i + n - 1].2).split(separator: " ").map(String.init))); i += n; continue buiten
            }
            i += 1
        }
        return uit
    }
    private func kandidaat(_ samen: String, _ staat: String, _ n: Int) -> String? {
        let s = Array(samen), k = Array(Self.klank(staat)); var beste: (Int, String)?
        for c in (per[k.first ?? "-"] ?? []) + (k.first == s.first ? [] : per[s.first!] ?? []) where n <= c.woorden + 2 && n >= c.woorden - 1 {
            if c.letters == s { return c.woord }
            if c.afkorting { continue }
            // "Hoogeveense" en "Silverstones" zijn geen fouten.
            if s.count > c.letters.count, Array(s.prefix(c.letters.count)) == c.letters { continue }
            if c.letters.count > s.count, Array(c.letters.prefix(s.count)) == s { continue }
            let d = c.klank == k ? 0 : min(c.klank.count, k.count) >= 7 ? Self.afstand(c.klank, k, hooguit: 1) : 9
            guard d == 0 && c.klank.count >= 4 || d == 1 else { continue }
            if d < beste?.0 ?? 9 { beste = (d, c.woord) }
        }
        return beste?.1
    }
    public func verbeter(_ t: String, blokken: Bool = false, gewoon: (String) -> Bool) -> String {
        leeg ? t : t.components(separatedBy: "\n").map { r in
            var w = r.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            let l = vervangingen(w, blokken: blokken, gewoon: gewoon); guard !l.isEmpty else { return r }
            for v in l.reversed() { w.replaceSubrange(v.plek, with: v.nieuw) }
            return w.joined(separator: " ")
        }.joined(separator: "\n")
    }

    // MARK: Leren van een verbetering

    public struct Voorstel: Hashable, Sendable, Identifiable { public var id: String { woord }; public let woord: String, hoorde: String }
    /// Welke woorden iemand verving. Alleen korte vervangingen; wie een zin herschrijft, leert de lijst niets.
    public static func voorstellen(oud: String, nieuw: String) -> [Voorstel] {
        let a = oud.split(whereSeparator: \.isWhitespace).map(String.init), b = nieuw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard a.count <= 2000, b.count <= 2000 else { return [] }
        let x = a.map { pel($0).1 }, y = b.map { pel($0).1 }
        // Langste gemeenschappelijke rij van woorden; wat ertussen valt is vervangen.
        var t = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in x.indices.reversed() { for j in y.indices.reversed() { t[i][j] = x[i] == y[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1]) } }
        var i = 0, j = 0, uit: [Voorstel] = []
        func neem(_ r: Range<Int>, _ s: Range<Int>) {
            guard (1...4).contains(r.count), (1...4).contains(s.count) else { return }
            let h = x[r].joined(separator: " "), w = y[s].joined(separator: " ")
            guard w.contains(where: \.isLetter), !w.contains(where: \.isNumber) || w.contains(where: \.isUppercase), letters(w) != "", w.count > 1 else { return }
            // Alleen een hoofdletter aan het begin van een zin is geen ander woord.
            if h.lowercased() == w.lowercased(), h.dropFirst() == w.dropFirst(), r.lowerBound == 0 || a[r.lowerBound - 1].last.map({ ".?!".contains($0) }) == true { return }
            if !uit.contains(where: { $0.woord == w }) { uit.append(.init(woord: w, hoorde: h)) }
        }
        while i < x.count || j < y.count {
            let i0 = i, j0 = j
            while i < x.count || j < y.count { if i < x.count, j < y.count, x[i] == y[j] { break }; if j >= y.count || (i < x.count && t[i + 1][j] >= t[i][j + 1]) { i += 1 } else { j += 1 } }
            if i > i0 || j > j0 { neem(i0..<i, j0..<j) }
            while i < x.count, j < y.count, x[i] == y[j] { i += 1; j += 1 }
        }
        return Array(uit.prefix(4))
    }
}
