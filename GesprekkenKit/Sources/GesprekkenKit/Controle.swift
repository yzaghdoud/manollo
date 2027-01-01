import Foundation

/// Wat er aan een gesprek ontbreekt, en waarom. In volgorde van belang.
public enum Gemis: Int, CaseIterable, Sendable, Comparable {
    case audioNietGeleverd, audioOnbekend, audioNooit, geenTranscript, audioKorter, audioLanger, audioOnleesbaar, transcriptDeels, overig
    public static func < (a: Gemis, b: Gemis) -> Bool { a.rawValue < b.rawValue }
    public var naam: String {
        switch self {
        case .audioNietGeleverd: "Krisp kon de audio niet leveren"
        case .audioOnbekend: "Audio ontbreekt, reden onbekend"
        case .audioNooit: "Krisp heeft geen audio"
        case .geenTranscript: "Geen transcript"
        case .audioKorter: "Audio korter dan het gesprek"
        case .audioLanger: "Audio langer dan het gesprek"
        case .audioOnleesbaar: "Audio nog niet gemeten"
        case .transcriptDeels: "Transcript lijkt niet volledig"
        case .overig: "Andere melding"
        }
    }
}

public struct Controleregel: Identifiable, Sendable {
    public let id: String; public let titel: String; public let start: Date; public let duur: Double
    public let alineas: Int; public let notities: Bool; public let acties: Int; public let audioDuur: Double?; public let heeftAudio: Bool; public let meldingen: [String]
    public let bron: String; public let url: URL?
    /// Klopt als de audio even lang is als de bron zegt.
    public var audioKlopt: Bool? { heeftAudio ? audioDuur.map { abs($0 - duur) <= max(5, duur * 0.02) } : nil }

    public var gemis: [Gemis] {
        var g = Set<Gemis>()
        for m in meldingen {
            if m.contains("kon de audio") { if !heeftAudio { g.insert(.audioNietGeleverd) } }
            else if m.contains("heeft geen audio") { if !heeftAudio { g.insert(.audioNooit) } }
            // Maakte de app zelf een transcript, dan mist er niets meer.
            else if m.localizedCaseInsensitiveContains("transcript") { if alineas == 0 { g.insert(.geenTranscript) } else if m.contains("niet volledig") { g.insert(.transcriptDeels) } }
            else { g.insert(.overig) }
        }
        if alineas == 0 { g.insert(.geenTranscript) }
        // Granola en Wispr hebben nooit audio; dat is geen gemis.
        if !heeftAudio, ["krisp", "opname"].contains(bron), g.isDisjoint(with: [.audioNietGeleverd, .audioNooit]) { g.insert(.audioOnbekend) }
        if heeftAudio {
            if audioDuur == nil { g.insert(.audioOnleesbaar) } else if audioKlopt == false { g.insert(audioDuur! < duur ? .audioKorter : .audioLanger) }
        }
        return g.sorted()
    }
    /// Eén regel uitleg; bij een andere melding staat die er zelf.
    public var uitleg: String {
        gemis.flatMap { g in g == .overig ? meldingen.filter { !$0.contains("audio van dit gesprek") && !$0.localizedCaseInsensitiveContains("transcript") }.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 } : [g.naam] }.joined(separator: ", ")
    }
    public static func bronnaam(_ b: String) -> String { ["krisp": "Krisp", "granola": "Granola", "wispr": "Wispr Flow", "opname": "Eigen opnames"][b] ?? b }
}

public extension [Controleregel] {
    /// Alleen aantallen en periodes, geen titels of namen. Veilig om door te geven.
    func overzicht(_ nu: Date = .now) -> String {
        let nl = Locale(identifier: "nl_NL"), dag = Date.FormatStyle(locale: nl).day().month().year()
        var r = ["Controle van het archief, \(nu.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: nl)))"]
        for (b, l) in Dictionary(grouping: self, by: \.bron).sorted(by: { ($1.value.count, $0.key) < ($0.value.count, $1.key) }) {
            r.append("\(Controleregel.bronnaam(b)): \(l.filter { $0.gemis.isEmpty }.count) van \(l.count) compleet")
            for g in Gemis.allCases {
                let x = l.filter { $0.gemis.contains(g) }.map(\.start); guard let a = x.min(), let z = x.max() else { continue }
                r.append("- \(g.naam): \(x.count) (\(a.formatted(dag)) tot en met \(z.formatted(dag)))")
            }
        }
        return r.joined(separator: "\n")
    }
}
