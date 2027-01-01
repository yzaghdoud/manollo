import Foundation
import FoundationModels
import GesprekkenKit

/// Bedenkt titels met het taalmodel dat in macOS zit. Dat draait op de Mac zelf; er gaat niets naar internet.
enum Titelmaker {
    static var kan: Bool { if case .available = SystemLanguageModel.default.availability { return true }; return false }
    static var waaromNiet: String {
        switch SystemLanguageModel.default.availability {
        case .available: ""
        case .unavailable(.appleIntelligenceNotEnabled): "Zet Apple Intelligence aan in Systeeminstellingen. Het model werkt op je Mac zelf."
        case .unavailable(.modelNotReady): "macOS haalt het taalmodel nog op. Probeer het straks opnieuw."
        default: "Deze Mac heeft geen ingebouwd taalmodel."
        }
    }
    @Generable struct Titel { @Guide(description: "Nederlandse titel van drie tot zeven woorden, zonder namen van sprekers, zonder datum en zonder het woord gesprek of overleg") let titel: String }
    private static let rol = "Je vat zakelijke overleggen samen in het Nederlands. Noem concreet waar het over ging. Gebruik alleen namen, plaatsen en getallen die letterlijk in de tekst staan. Verzin niets."

    private static func sessie() -> LanguageModelSession { LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: rol) }

    // MARK: Samenvatting

    @Generable struct Punten { @Guide(description: "Hooguit drie korte zinnen over wat is besproken, besloten of afgesproken. Leeg als het alleen om gebabbel gaat.", .maximumCount(3)) let punten: [String] }
    @Generable struct Kort {
        @Guide(description: "Twee of drie zinnen: waar het gesprek over ging en wat eruit kwam") let samenvatting: String
        @Guide(description: "De belangrijkste punten en afspraken, elk een korte zin", .maximumCount(6)) let punten: [String]
    }
    private static func klopt(_ p: [String], _ stof: [String]) -> [String] {
        var gehad = Set<String>()
        return p.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -*\n")) }.filter { $0.count > 8 && Titelhulp.verzonnen($0, stof).isEmpty && gehad.insert($0.lowercased()).inserted }
    }
    @Generable struct Oordeel {
        @Guide(description: "De zin uit het gesprek die hier het dichtst bij komt, letterlijk overgenomen") let zin: String
        @Guide(description: "Waar als die zin precies hetzelfde zegt. Onwaar als de bewering verder gaat, iets anders zegt of iets als besloten of klaar voorstelt dat dat niet is.") let klopt: Bool
    }
    /// Houdt een zin nog eens tegen het deel van het gesprek waar hij het meest op lijkt.
    static func staatErin(_ zin: String, _ stof: [String]) async -> Bool {
        func w(_ t: String) -> Set<String> { Set(t.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 }.map(String.init)) }
        let z = w(zin)
        for s in stof.map({ ($0, z.intersection(w($0)).count) }).sorted(by: { $0.1 > $1.1 }).prefix(2) {
            let v = "Gesprek:\n\(s.0)\n\nBewering: \(zin)\n\nZegt het gesprek dit ook echt?"
            if let r = try? await sessie().respond(to: v, generating: Oordeel.self, options: .init(temperature: 0, maximumResponseTokens: 160)).content, r.klopt { return true }
        }
        return false
    }
    private static func zinnen(_ t: String) -> [String] {
        var uit: [String] = []; t.enumerateSubstrings(in: t.startIndex..., options: [.bySentences, .localized]) { z, _, _, _ in if let z = z?.trimmingCharacters(in: .whitespacesAndNewlines), !z.isEmpty { uit.append(z) } }; return uit
    }
    /// Punten die niets toevoegen vallen weg: al gezegd, of alleen "wordt besproken".
    private static func nieuw(_ p: [String], naast kort: String) -> [String] {
        func w(_ t: String) -> Set<String> { Set(t.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 || $0.allSatisfy(\.isNumber) }.map(String.init)) }
        var gehad = [w(kort)], uit: [String] = []
        for x in p where x.range(of: "(wordt|worden|werd|werden|is|zijn) (ook )?(als [a-z ]+ )?(besproken|genoemd)( als [a-z ]+)?\\.?$", options: .regularExpression) == nil {
            let v = w(x); guard !v.isEmpty, !gehad.contains(where: { Double(v.intersection($0).count) >= 0.75 * Double(v.count) }) else { continue }
            gehad.append(v); uit.append(x)
        }
        return uit
    }
    /// Eerst per stuk de punten, daarna één geheel. Zinnen met een naam of getal dat niet in het gesprek voorkomt vallen af.
    static func vatSamen(_ stof: [String]) async throws -> Samenvatting {
        guard stof.reduce(0, { $0 + $1.count }) > 120 else { throw Fout("Te kort om samen te vatten.") }
        let taak = "Lees dit deel van een gesprek. Schrijf in het Nederlands op wat er is besproken, besloten of afgesproken, en door wie.\n\n"
        var bron = stof
        if stof.count > 1 {
            bron = []
            for s in stof { try Task.checkCancellation(); if let r = try? await sessie().respond(to: taak + s, generating: Punten.self, options: .init(temperature: 0.1, maximumResponseTokens: 220)) { bron += klopt(r.content.punten, [s]) } }
            // Bij heel lange gesprekken zijn zelfs de punten te veel voor één keer: dan nog een ronde.
            while bron.reduce(0, { $0 + $1.count }) > 5500 {
                var delen: [String] = [], nu = ""; for p in bron { if nu.count + p.count > 2600 { delen.append(nu); nu = "" }; nu += "- \(p)\n" }; if !nu.isEmpty { delen.append(nu) }
                var minder: [String] = []
                for d in delen { try Task.checkCancellation(); if let r = try? await sessie().respond(to: "Houd de drie belangrijkste punten over.\n\n" + d, generating: Punten.self, options: .init(temperature: 0.1, maximumResponseTokens: 220)) { minder += klopt(r.content.punten, [d]) } }
                guard !minder.isEmpty, minder.count < bron.count else { bron = Array(bron.prefix(40)); break }
                bron = minder
            }
        }
        guard !bron.isEmpty else { throw Fout("Er is weinig besproken om samen te vatten.") }
        let t = stof.count > 1 ? bron.map { "- " + $0 }.joined(separator: "\n") : bron[0]
        var beste: Samenvatting?
        for poging in 0..<3 {
            let r = try await sessie().respond(to: "Vat dit gesprek kort samen in het Nederlands. Houd feiten uit elkaar: zet een bedrag, datum of percentage alleen bij het onderwerp waar het in het gesprek bij hoort.\n\n\(t)", generating: Kort.self, options: .init(temperature: poging == 0 ? 0.1 : 0.6, maximumResponseTokens: 500)).content
            let s = Samenvatting(kort: r.samenvatting.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " \u{2014} ", with: ", ").replacingOccurrences(of: " \u{2013} ", with: ", "), punten: [])
            let p = klopt(r.punten, stof)
            if Titelhulp.verzonnen(s.kort, stof).isEmpty, !s.kort.isEmpty { 
                var kort: [String] = [], punten: [String] = []
                for z in zinnen(s.kort) { try Task.checkCancellation(); if await staatErin(z, stof) { kort.append(z) } }
                for z in nieuw(p, naast: s.kort) { try Task.checkCancellation(); if await staatErin(z, stof) { punten.append(z) } }
                if kort.isEmpty, !punten.isEmpty { kort = [punten.removeFirst()] }
                if !kort.isEmpty { return .init(kort: kort.joined(separator: " "), punten: punten) }
                continue
            }
            if beste == nil, let e = p.first, await staatErin(e, stof) { beste = .init(kort: e, punten: []) }
        }
        if let beste { return beste }
        throw Fout("De samenvatting klopte niet met het gesprek en is weggelaten.")
    }

    // MARK: Titel

    /// `niet`: eerdere voorstellen, zodat een nieuw voorstel echt anders is.
    static func bedenk(_ stof: [String], niet: [String] = []) async throws -> String {
        guard !stof.isEmpty else { throw Fout("Er is te weinig tekst voor een titel.") }
        var kern = stof[0]
        if stof.count > 1 {
            var punten: [String] = []
            for s in stof {
                try Task.checkCancellation()
                if let r = try? await sessie().respond(to: "Waar gaat dit deel van een overleg over? Antwoord met één zin.\n\n\(s)", options: .init(temperature: 0.2, maximumResponseTokens: 70)) { punten.append("- " + r.content) }
            }
            if !punten.isEmpty { kern = punten.joined(separator: "\n") }
        }
        let anders = niet.isEmpty ? "" : "\nGebruik een andere titel dan: \(niet.joined(separator: "; "))."
        for p in 0..<5 {
            let r = try await sessie().respond(to: "Bedenk een titel voor dit overleg.\(anders)\n\n\(kern)", generating: Titel.self, options: .init(temperature: niet.isEmpty && p == 0 ? 0.2 : 0.9, maximumResponseTokens: 60))
            if let t = Titelhulp.netjes(r.content.titel), !niet.contains(t), Titelhulp.verzonnen(t, stof).isEmpty { return t }
        }
        throw Fout("Er kwam geen bruikbare titel uit.")
    }
}
