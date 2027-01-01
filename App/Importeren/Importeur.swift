import SwiftUI
import GesprekkenKit

enum Online: String, CaseIterable, Identifiable {
    case krisp, granola
    var id: String { rawValue }
    var naam: String { self == .krisp ? "Krisp" : "Granola" }
}

/// Haalt gesprekken uit Krisp, Granola en Wispr Flow en levert ze versleuteld in bij de kluis. Daar verandert niets.
@MainActor @Observable final class Importeur {
    struct Mis: Identifiable { let id = UUID(); let titel: String, reden: String }
    private(set) var verbonden: Set<Online> = []
    private(set) var ronde: [Online: Ronde] = [:]
    private(set) var bezig: Online?
    private(set) var inloggen: Online?
    private(set) var stap = ""
    private(set) var deel: Double?
    private(set) var uitkomst: [Online: String] = [:]
    private(set) var fout: [Online: String] = [:]
    private(set) var mislukt: [Online: [Mis]] = [:]
    /// Bronnen die elke vrijdag vanzelf worden opgehaald.
    private(set) var uit = Set(UserDefaults.standard.stringArray(forKey: "nietWekelijks") ?? [])

    @ObservationIgnored private let lijn = Ophaallijn()
    @ObservationIgnored private var taak: Task<Void, Never>?
    @ObservationIgnored private var bewijs: [String: Data] = [:]
    @ObservationIgnored private var plek: Plek?
    @ObservationIgnored private var lees: (Online) throws -> Data = { _ in throw Fout("De kluis is op slot.") }
    @ObservationIgnored private var proefadres: [Online: String] = [:]
    var druk: Bool { bezig != nil || inloggen != nil }

    init() {
        lijn.vernieuwd = { [weak self] b, d in
            guard let self, let o = Online.allCases.first(where: { self.adres($0) == b }) else { return }
            bewijs[o.rawValue] = d; if let plek { do { try Aanmeldbewijs.bewaar(d, bron: o.rawValue, plek: plek) } catch { fout[o] = error.localizedDescription } }
        }
        lijn.voortgang = { [weak self] v in self?.audiodeel = v }
        #if DEBUG
        for b in Online.allCases { if let a = Proef.argument("-nep" + b.rawValue) { proefadres[b] = a } }
        #endif
    }
    @ObservationIgnored private var teller = (nu: 0, van: 0)
    private var audiodeel = 0.0 { didSet { if teller.van > 0 { deel = (Double(teller.nu) + audiodeel) / Double(teller.van) } } }
    private func adres(_ b: Online) -> String { proefadres[b].map { b.rawValue + "@" + $0 } ?? b.rawValue }

    /// Welke kluis het is, en hoe het bewijs te openen is zolang die open is.
    func koppel(_ p: Plek?, lees l: @escaping (Online) throws -> Data) { plek = p; lees = l; kijk() }
    func kijk() {
        guard let plek, plek.bestaat else { verbonden = []; ronde = [:]; return }
        let v = Set(Online.allCases.filter { Aanmeldbewijs.bestaat($0.rawValue, plek) }); if v != verbonden { verbonden = v }
        for b in Online.allCases { let r = Ronde.lees(plek, b.rawValue); if ronde[b] != r { ronde[b] = r } }
    }

    // MARK: Verbinden

    func verbind(_ b: Online) {
        guard !druk, let plek else { return }
        inloggen = b; fout[b] = nil; uitkomst[b] = nil
        taak = Task {
            do { let d = try await lijn.verbind(adres(b)); try Aanmeldbewijs.bewaar(d, bron: b.rawValue, plek: plek); bewijs[b.rawValue] = d }
            catch is CancellationError {} catch { fout[b] = error.localizedDescription }
            inloggen = nil; bewijs = [:]; kijk(); NSApp.activate()
        }
    }
    func verbreek(_ b: Online) { guard bezig != b, let plek else { return }; Aanmeldbewijs.wis(b.rawValue, plek); fout[b] = nil; uitkomst[b] = nil; mislukt[b] = nil; kijk() }
    func stop() { taak?.cancel(); lijn.stop() }
    func zetWekelijks(_ b: Online, _ aan: Bool) { if aan { uit.remove(b.rawValue) } else { uit.insert(b.rawValue) }; UserDefaults.standard.set(uit.sorted(), forKey: "nietWekelijks") }

    /// Elke vrijdag om 17:00, of zodra de app daarna weer open is.
    func opTijd() {
        guard !druk, plek != nil else { return }; kijk()
        if let b = Online.allCases.first(where: { b in let r = ronde[b] ?? Ronde(); return verbonden.contains(b) && !uit.contains(b.rawValue) && r.gelukt != nil && r.aanDeBeurt() && (r.laatst.map { Date().timeIntervalSince($0) > 3 * 3600 } ?? true) }) { haal(b) }
    }

    // MARK: Ophalen

    func haal(_ b: Online) {
        guard !druk, let plek else { return }
        do { bewijs[b.rawValue] = try lees(b) } catch { fout[b] = error.localizedDescription; return }
        bezig = b; fout[b] = nil; uitkomst[b] = nil; mislukt[b] = []; stap = "Gesprekken opvragen"; deel = nil
        let wakker = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Gesprekken ophalen")
        taak = Task {
            var r = Ronde.lees(plek, b.rawValue); let eerder = r; r.laatst = .now; r.fout = nil; r.nieuw = 0; r.mislukt = 0
            do {
                let pub = try KluisMeta.openbaar(plek)
                r.nieuw = b == .krisp ? try await krisp(plek, pub) : try await granola(plek, pub)
                r.mislukt = mislukt[b]?.count ?? 0
                uitkomst[b] = r.nieuw == 0 && r.mislukt == 0 ? "Alles was al binnen." : r.nieuw == 1 ? "1 gesprek opgehaald." : "\(r.nieuw) gesprekken opgehaald."
                if r.mislukt == 0 { r.gelukt = .now } else { r.fout = r.mislukt == 1 ? "1 gesprek kwam niet binnen uit \(b.naam)." : "\(r.mislukt) gesprekken kwamen niet binnen uit \(b.naam)." }
            } catch is CancellationError { uitkomst[b] = "Gestopt. Wat binnen is, blijft binnen."; r = eerder }
            catch {
                if (error as? Bronfout)?.soort == .verlopen { Aanmeldbewijs.wis(b.rawValue, plek) }
                fout[b] = error.localizedDescription; r.fout = error.localizedDescription
            }
            r.schrijf(plek, b.rawValue); ronde[b] = r
            bewijs = [:]; bezig = nil; deel = nil; teller = (0, 0); ProcessInfo.processInfo.endActivity(wakker); kijk()
        }
    }
    private func vraag(_ b: Online, _ o: String, _ w: [String: Any]) async throws -> [String] {
        try Task.checkCancellation(); guard let d = bewijs[b.rawValue] else { throw Fout("Verbind eerst met \(b.naam).") }
        return try await lijn.roep(adres(b), d, o, w)
    }
    private func alBinnen(_ plek: Plek) -> Set<String> {
        Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: plek.binnen))) ?? []).union(Postvak.wachtend(plek).map { $0.deletingPathExtension().lastPathComponent })
    }
    private func ruimte(_ plek: Plek) throws {
        if let v = try? plek.map.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, v < 3_000_000_000 { throw Fout("Er is minder dan 3 GB vrij waar je gesprekken staan. Maak ruimte en haal de rest daarna op.") }
    }
    /// Loopt alles langs. Een enkel gesprek dat mislukt houdt de rest niet tegen; valt de verbinding weg, dan wel.
    private func langs<T>(_ b: Online, _ plek: Plek, _ lijst: [T], _ titel: (T) -> String, _ doe: (T) async throws -> Void) async throws -> Int {
        var goed = 0, achterElkaar = 0
        for (i, x) in lijst.enumerated() {
            try Task.checkCancellation(); try ruimte(plek)
            teller = (i, lijst.count); audiodeel = 0; stap = "\(i + 1) van \(lijst.count)"
            do { try await doe(x); goed += 1; achterElkaar = 0 }
            catch is CancellationError { throw CancellationError() }
            catch {
                if (error as? Bronfout)?.soort == .verlopen { throw error }
                mislukt[b, default: []].append(.init(titel: titel(x), reden: error.localizedDescription)); achterElkaar += 1
                if achterElkaar == 5 { throw Fout("Vijf gesprekken achter elkaar lukten niet: \(error.localizedDescription) Probeer het later opnieuw; wat binnen is, blijft binnen.") }
            }
        }
        return goed
    }

    // MARK: Krisp

    private func json(_ b: [String]) throws -> Krisp.JSON {
        for t in b { if let j = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? Krisp.JSON { return j } }
        throw Fout("Krisp gaf een antwoord in een onbekende vorm.")
    }
    private func krisp(_ plek: Plek, _ pub: Data) async throws -> Int {
        var gezien = alBinnen(plek), nieuw: [(Pakket, Krisp.JSON)] = [], o = 0
        while true {
            let m = try json(await vraag(.krisp, "search_meetings", ["limit": 50, "offset": o]))["meetings"] as? [Krisp.JSON] ?? []
            for x in m { if let p = Krisp.pakket(x), gezien.insert(p.bronId).inserted { nieuw.append((p, x)) } }
            o += m.count; stap = "Gesprekken opvragen, \(o) gezien"; if m.count < 50 { break }
        }
        guard !nieuw.isEmpty else { return 0 }
        stap = "Mappen opvragen"
        var mappen: [String: [Pakket.Map]] = [:], mapfout: String?
        do {
            for f in try json(await vraag(.krisp, "list_folders", ["limit": 200]))["folders"] as? [Krisp.JSON] ?? [] {
                guard let id = f["folder_id"] as? String, let naam = f["name"] as? String else { continue }; var v = 0
                while true {
                    let m = try json(await vraag(.krisp, "search_meetings", ["folder_ids": [id], "fields": ["name"], "limit": 50, "offset": v]))["meetings"] as? [Krisp.JSON] ?? []
                    for x in m { if let k = x["meeting_id"] as? String { mappen[k, default: []].append(.init(id: id, naam: naam)) } }
                    v += m.count; if m.count < 50 { break }
                }
            }
        } catch is CancellationError { throw CancellationError() } catch { mapfout = "De mappen konden niet worden opgehaald." }
        return try await langs(.krisp, plek, nieuw, { $0.0.titel }) { n in
            var p = n.0; p.mappen = mappen[p.bronId] ?? []; if let mapfout { p.meldingen.append(mapfout) }
            @MainActor func document(_ delen: [String]) async throws -> Krisp.JSON {
                let r = try json(await vraag(.krisp, "get_multiple_documents", ["ids": [p.bronId], "format": "json", "include": delen]))
                guard let d = (r["results"] as? [Krisp.JSON])?.first(where: { $0["id"] as? String == p.bronId })?["document"] as? Krisp.JSON else { throw Fout("Krisp gaf dit gesprek niet terug.") }
                return d
            }
            let d = try await document(["notes", "agenda", "summary", "key_points", "action_items", "tags", "recording"]); Krisp.vul(&p, d)
            let t = try await document(["transcript"]); Krisp.vul(&p, t)
            if p.alineas.isEmpty { p.meldingen.append("Krisp heeft geen transcript van dit gesprek.") }
            else if Krisp.lijktAfgekapt(t["transcript"] as? String ?? "", alineas: p.alineas, duur: p.duur) { p.meldingen.append("Het transcript lijkt niet volledig.") }
            // De downloadlink is tijdelijk en hoort niet in het archief.
            var kaal = d; kaal["recording"] = nil
            p.ruw = String(decoding: try JSONSerialization.data(withJSONObject: ["zoek": n.1, "document": kaal, "transcript": t["transcript"] ?? ""], options: [.sortedKeys]), as: UTF8.self)
            if let u = (d["recording"] as? Krisp.JSON)?["url"] as? String {
                let naam = "\(p.bronId)-\(UUID().uuidString.prefix(8)).gspa"
                do {
                    let a = try await lijn.audio(adres(.krisp), u, doel: plek.postvak.appendingPathComponent(naam)), uti = AudioSoort.uti(a.begin)
                    if uti == nil { p.meldingen.append("De audio heeft een soort die deze Mac misschien niet afspeelt.") }
                    p.audio = .init(bestand: naam, sleutel: a.sleutel, lengte: a.lengte, uti: uti)
                } catch let f as Bronfout where f.soort == .weg { p.meldingen.append("Krisp kon de audio van dit gesprek niet leveren.") }
            } else { p.meldingen.append("Krisp heeft geen audio van dit gesprek.") }
            try Postvak.leverIn(p, plek: plek, openbaar: pub)
        }
    }

    // MARK: Granola

    /// Granola laat maar een aantal vragen per uur toe; even wachten helpt bij een korte piek.
    private func rustig(_ o: String, _ w: [String: Any]) async throws -> [String] {
        for wacht in [15, 45, 90, 0] {
            do { return try await vraag(.granola, o, w) }
            catch let f as Bronfout where f.soort == .geweigerd && f.tekst.localizedCaseInsensitiveContains("rate limit") {
                if wacht == 0 { break }
                let was = stap; stap = "Granola vraagt om even te wachten"; try await Task.sleep(for: .seconds(wacht)); stap = was
            }
        }
        throw Fout("Granola laat voorlopig niets meer toe. Probeer het over een uur opnieuw.")
    }
    private func granola(_ plek: Plek, _ pub: Data) async throws -> Int {
        var gezien = alBinnen(plek), nieuw: [Pakket] = [], volgende: String?, totaal = 0
        repeat {
            let z = Granola.zoekblad(try await rustig("search_meetings", volgende.map { ["cursor": $0] } ?? ["from_date": "2015-01-01", "limit": 100]))
            // Liever stoppen dan stilletjes iets overslaan.
            if z.pakketten.isEmpty, (z.aantal ?? 1) > 0 { throw Fout("Granola antwoordt anders dan deze versie kent. Er is niets opgehaald.") }
            totaal += z.pakketten.count; stap = "Gesprekken opvragen, \(totaal) gezien"
            nieuw += z.pakketten.filter { gezien.insert($0.bronId).inserted }; volgende = z.verder
        } while volgende != nil
        var documenten: [String: Pakket] = [:], ruw: [String: String] = [:]
        for i in stride(from: 0, to: nieuw.count, by: 5) {
            let l = nieuw[i..<min(i + 5, nieuw.count)]; stap = "Notities opvragen, \(i) van \(nieuw.count)"
            @MainActor func vul(_ ids: [String]) async throws {
                let b = try await rustig("get_meetings", ["meeting_ids": ids, "attachments": "none"])
                for d in Granola.documenten(b) { documenten[d.bronId] = d; if ids.count == 1 { ruw[d.bronId] = b.joined(separator: "\n") } }
            }
            try await vul(l.map { kenmerk($0.bronId) })
            // Wat niet in één antwoord paste, los opvragen.
            for m in l where documenten[m.bronId] == nil { try await vul([kenmerk(m.bronId)]) }
        }
        return try await langs(.granola, plek, nieuw, \.titel) { z in
            guard var p = documenten[z.bronId] else { throw Fout("Granola gaf de notities niet terug.") }
            if p.mappen.isEmpty { p.mappen = z.mappen }; if p.aanwezigen.isEmpty { p.aanwezigen = z.aanwezigen }; p.url = p.url ?? z.url; p.eigenaar = p.eigenaar ?? z.eigenaar
            var tekst = "", vanaf = 0, reden: String?
            do {
                while true {
                    guard let d = Granola.transcriptdeel(try await rustig("get_meeting_transcript", ["meeting_id": kenmerk(z.bronId), "include_timestamps": true, "offset": vanaf])) else { throw Fout("Granola gaf het transcript in een onbekende vorm.") }
                    tekst += d.tekst; reden = d.reden
                    guard let v = d.verder, v > vanaf, d.reden == nil else { break }; vanaf = v
                }
            } catch let f as Bronfout where f.soort == .geweigerd { reden = f.tekst }
            p.alineas = Granola.alineas(tekst, ik: p.eigenaar)
            if p.alineas.isEmpty {
                let r = reden?.lowercased() ?? ""
                p.meldingen.append(r.contains("pending") || r.contains("not_happened") ? "Het transcript is bij Granola nog niet klaar." : ["plan", "upgrade", "paid", "business"].contains(where: r.contains) ? "Granola geeft transcripten alleen bij een betaald abonnement." : "Granola heeft geen transcript van dit gesprek.")
            } else if p.duur <= 0, let l = p.alineas.last, l.start > 0 { p.duur = l.start + max(2, Double(l.tekst.split(separator: " ").count) / 2.5) }
            p.ruw = [ruw[z.bronId] ?? "", tekst].joined(separator: "\n")
            try Postvak.leverIn(p, plek: plek, openbaar: pub)
        }
    }
    private func kenmerk(_ id: String) -> String { id.hasPrefix("not-") ? "not_" + id.dropFirst(4) : id }

    // MARK: Wispr Flow

    func leverIn(_ l: [Pakket]) throws -> Int {
        guard let plek else { throw Fout("Er is nog geen kluis.") }
        let pub = try KluisMeta.openbaar(plek), binnen = alBinnen(plek), nieuw = l.filter { !binnen.contains($0.bronId) }
        for p in nieuw { try Postvak.leverIn(p, plek: plek, openbaar: pub) }
        return nieuw.count
    }
}
