import Foundation

/// Eén gesprek zoals de iPhone het krijgt: alleen tekst, geen geluid en geen sleutels.
public struct Leesgesprek: Codable, Identifiable, Equatable, Sendable {
    public struct Mens: Codable, Equatable, Sendable {
        public let naam: String, bekend: Bool, tijd: Double
        public init(naam: String, bekend: Bool, tijd: Double) { self.naam = naam; self.bekend = bekend; self.tijd = tijd }
    }
    public struct Zin: Codable, Equatable, Sendable {
        /// Plek in `mensen`, of niemand.
        public let wie: Int?, start: Double, tekst: String
        public init(wie: Int?, start: Double, tekst: String) { self.wie = wie; self.start = start; self.tekst = tekst }
    }
    public struct Taak: Codable, Equatable, Sendable {
        public let wie: String?, tekst: String, klaar: Bool
        public init(wie: String?, tekst: String, klaar: Bool) { self.wie = wie; self.tekst = tekst; self.klaar = klaar }
    }
    public let id: String, titel: String, start: Date, duur: Double, map: String?
    /// Het kenmerk van de opname, als die van een iPhone of van Manollo zelf komt. Zo weet de iPhone dat zijn opname is aangekomen.
    public let opname: String?
    /// Waar het over ging, in een paar zinnen.
    public let kort: String
    /// Notities met eenvoudige opmaak: koppen, punten en vet.
    public let notities: String
    public let mensen: [Mens], zinnen: [Zin], taken: [Taak]
    public init(id: String, titel: String, start: Date, duur: Double, map: String?, opname: String?, kort: String, notities: String, mensen: [Mens], zinnen: [Zin], taken: [Taak]) {
        self.id = id; self.titel = titel; self.start = start; self.duur = duur; self.map = map; self.opname = opname; self.kort = kort; self.notities = notities; self.mensen = mensen; self.zinnen = zinnen; self.taken = taken
    }

    public struct Stukje: Equatable, Sendable, Identifiable { public let id: Int, wie: Int?, breed: Int }
    /// Wie wanneer praat, in hooguit `vakken` stukjes: per stukje wie daar het meest aan het woord is.
    public func balk(_ vakken: Int) -> [Stukje] {
        guard let eerste = zinnen.first, vakken > 0 else { return [] }
        let eind = max(duur, zinnen.last!.start + 1), stap = (eind - eerste.start) / Double(vakken); guard stap > 0 else { return [] }
        var tijd = Array(repeating: [Int: Double](), count: vakken)
        for (n, z) in zinnen.enumerated() {
            let tot = n + 1 < zinnen.count ? zinnen[n + 1].start : eind; var t = z.start
            while t < tot {
                let v = min(vakken - 1, max(0, Int((t - eerste.start) / stap))), grens = v == vakken - 1 ? tot : min(tot, eerste.start + Double(v + 1) * stap)
                guard grens > t + 1e-6 else { t += 1e-3; continue }
                tijd[v][z.wie ?? -1, default: 0] += grens - t; t = grens
            }
        }
        var uit: [(Int?, Int)] = []
        for v in tijd {
            let w = v.max { ($0.value, -$0.key) < ($1.value, -$1.key) }.map { $0.key < 0 ? nil : $0.key } ?? uit.last?.0
            if let l = uit.last, l.0 == w { uit[uit.count - 1].1 += 1 } else { uit.append((w, 1)) }
        }
        return uit.enumerated().map { .init(id: $0, wie: $1.0, breed: $1.1) }
    }
}
