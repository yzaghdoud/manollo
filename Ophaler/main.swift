import Foundation

/// Het enige deel van Manollo dat internet op mag. Het praat alleen met Krisp en Granola, bewaart niets en kan niet bij de kluis.
final class Dienst: NSObject, Ophaaldienst, @unchecked Sendable {
    weak var lijn: NSXPCConnection?
    private let sessie: URLSession
    private let slot = NSLock()
    private var taken: [UUID: Task<Void, Never>] = [:], open: [String: Verbinding] = [:]
    override init() { let c = URLSessionConfiguration.ephemeral; c.urlCache = nil; c.httpCookieStorage = nil; sessie = URLSession(configuration: c) }
    private var klant: Ophaalklant? { lijn?.remoteObjectProxyWithErrorHandler { _ in } as? Ophaalklant }

    private func doe(_ werk: @escaping @Sendable () async -> Void) {
        let id = UUID(); slot.lock(); defer { slot.unlock() }
        taken[id] = Task { await werk(); self.klaar(id) }
    }
    private func klaar(_ id: UUID) { slot.withLock { _ = taken.removeValue(forKey: id) } }
    func stop() { slot.withLock { taken.values.forEach { $0.cancel() } } }
    private static func uitleg(_ e: Error) -> (String, Int) {
        if let f = e as? Fout { return (f.tekst, f.soort.rawValue) }
        if e is CancellationError || (e as? URLError)?.code == .cancelled { return ("Gestopt.", Ophaalfout.gestopt.rawValue) }
        if e is URLError { return ("Er is geen verbinding. Controleer je internet en probeer het opnieuw.", 0) }
        return (e.localizedDescription, 0)
    }

    func verbind(_ bron: String, antwoord: @escaping (Data?, String?) -> Void) {
        doe { do {
            let b = try Bron.van(bron), s = self.sessie
            let w = try await Aanmelding(bron: b, sessie: s).verbind { u in
                // In de proef volgt dit onderdeel zelf de verwijzing, zonder browser.
                if b.proef { Task { _ = try? await s.data(from: u) } } else { self.klant?.open(u) }
            }
            antwoord(try JSONEncoder().encode(w), nil)
        } catch { antwoord(nil, Self.uitleg(error).0) } }
    }
    func roep(_ bron: String, bewijs: Data, opdracht: String, waarden: Data, antwoord: @escaping (Data?, String?, Int) -> Void) {
        doe { do {
            let b = try Bron.van(bron); guard b.opdrachten.contains(opdracht) else { throw Fout("Deze opdracht is niet toegestaan.") }
            let v = self.slot.withLock { () -> Verbinding in if let v = self.open[bron] { return v }; let v = Verbinding(b, self.sessie); self.open[bron] = v; return v }
            let blokken = try await v.roep(opdracht, waarden, try JSONDecoder().decode(Bewijs.self, from: bewijs)) { n in
                guard let d = try? JSONEncoder().encode(n), let k = self.klant else { return }
                // Pas verder als de app het nieuwe bewijs heeft bewaard.
                await withCheckedContinuation { c in k.vernieuwd(bron, bewijs: d) { c.resume() } }
            }
            antwoord(try JSONEncoder().encode(blokken), nil, 0)
        } catch { let u = Self.uitleg(error); antwoord(nil, u.0, u.1) } }
    }
    func audio(_ bron: String, adres: String, naar: FileHandle, antwoord: @escaping (Int64, String?, Int) -> Void) {
        doe {
            defer { try? naar.close() }
            do {
                let b = try Bron.van(bron); guard let u = URL(string: adres) else { throw Fout("De audio staat op een onverwacht adres.") }
                let n = try await Audiostroom(b, naar) { self.klant?.voortgang($0) }.haal(u)
                try? naar.close(); antwoord(n, nil, 0)
            } catch { try? naar.close(); let u = Self.uitleg(error); antwoord(0, u.0, u.1) }
        }
    }
}

/// MCP over HTTPS. Herhaalt bij drukte en ververst de aanmelding als dat nodig is.
actor Verbinding {
    private let bron: Bron, sessie: URLSession
    private var nummer = 0, kenmerk: String?, begonnen = false
    init(_ b: Bron, _ s: URLSession) { bron = b; sessie = s }
    typealias Nieuw = @Sendable (Bewijs) async -> Void

    func roep(_ opdracht: String, _ waarden: Data, _ b: Bewijs, nieuw: Nieuw) async throws -> [String] {
        var bewijs = b
        if !begonnen {
            _ = try await stuur("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any], "clientInfo": ["name": "Manollo", "version": "1.0"]], &bewijs, nieuw)
            _ = try await stuur("notifications/initialized", [:], &bewijs, nieuw, melding: true); begonnen = true
        }
        let r = try await stuur("tools/call", ["name": opdracht, "arguments": try JSONSerialization.jsonObject(with: waarden)], &bewijs, nieuw)
        var blokken = (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        if r["isError"] as? Bool == true { throw Fout(String(blokken.joined(separator: " ").prefix(400)), .geweigerd) }
        if let s = r["structuredContent"] as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: s) { blokken.insert(String(decoding: d, as: UTF8.self), at: 0) }
        return blokken
    }
    private func stuur(_ methode: String, _ params: [String: Any], _ bewijs: inout Bewijs, _ nieuw: Nieuw, melding: Bool = false) async throws -> [String: Any] {
        nummer += 1; let mijn = nummer
        var lijf: [String: Any] = ["jsonrpc": "2.0", "method": methode, "params": params]; if !melding { lijf["id"] = mijn }
        var poging = 0, ververst = false
        while true {
            try Task.checkCancellation()
            if bewijs.verloopt < Date().addingTimeInterval(60) { bewijs = try await Aanmelding(bron: bron, sessie: sessie).ververs(bewijs); await nieuw(bewijs); ververst = true }
            var r = URLRequest(url: bron.mcp); r.httpMethod = "POST"; r.timeoutInterval = 180
            r.setValue("Bearer \(bewijs.token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept"); r.setValue("2025-06-18", forHTTPHeaderField: "MCP-Protocol-Version")
            if let k = kenmerk { r.setValue(k, forHTTPHeaderField: "Mcp-Session-Id") }
            r.httpBody = try JSONSerialization.data(withJSONObject: lijf)
            let (d, a) = try await sessie.data(for: r), h = a as! HTTPURLResponse
            if h.statusCode == 401 {
                if ververst { throw Fout("De aanmelding bij \(bron.naam) is verlopen. Verbind opnieuw.", .verlopen) }
                bewijs = try await Aanmelding(bron: bron, sessie: sessie).ververs(bewijs); await nieuw(bewijs); ververst = true; continue
            }
            if h.statusCode == 404, kenmerk != nil, begonnen { kenmerk = nil; begonnen = false; throw Fout("\(bron.naam) verbrak de verbinding. Probeer het opnieuw.") }
            if h.statusCode == 429 || h.statusCode >= 500, poging < 5 {
                poging += 1; let wacht = Double(h.value(forHTTPHeaderField: "Retry-After") ?? "") ?? pow(2, Double(poging))
                try await Task.sleep(for: .seconds(min(wacht, 60))); continue
            }
            guard (200..<300).contains(h.statusCode) else { throw Fout("\(bron.naam) gaf een fout (\(h.statusCode)).") }
            if let k = h.value(forHTTPHeaderField: "Mcp-Session-Id") { kenmerk = k }
            if melding { return [:] }
            let j = try uitpakken(d, soort: h.value(forHTTPHeaderField: "Content-Type") ?? "", id: mijn)
            if let f = j["error"] as? [String: Any] { throw Fout("\(bron.naam): \(f["message"] as? String ?? "onbekende fout")") }
            return j["result"] as? [String: Any] ?? [:]
        }
    }
    /// Gewone JSON, of een stroom met "data:"-regels.
    private func uitpakken(_ d: Data, soort: String, id: Int) throws -> [String: Any] {
        if soort.contains("event-stream") {
            for blok in String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
                let s = blok.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                if let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], (j["id"] as? NSNumber)?.intValue == id { return j }
            }
            throw Fout("\(bron.naam) gaf een onvolledig antwoord.")
        }
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Fout("\(bron.naam) gaf een onleesbaar antwoord.") }
        return j
    }
}

/// Geeft elk ontvangen stuk audio meteen door; er blijft niets staan.
final class Audiostroom: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let bron: Bron, naar: FileHandle, voortgang: (Double) -> Void
    private var verwacht: Int64 = -1, gehad: Int64 = 0, gemeld = 0.0, fout: Error?, c: CheckedContinuation<Int64, Error>?
    init(_ b: Bron, _ h: FileHandle, _ v: @escaping (Double) -> Void) { bron = b; naar = h; voortgang = v }

    func haal(_ u: URL) async throws -> Int64 {
        guard bron.mag(u) else { throw Fout("De audio staat op een onverwacht adres.") }
        let cfg = URLSessionConfiguration.ephemeral; cfg.urlCache = nil; cfg.timeoutIntervalForRequest = 90
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil); defer { s.finishTasksAndInvalidate() }
        let t = s.dataTask(with: u)
        return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { c = $0; t.resume() } } onCancel: { t.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest, completionHandler h: @escaping (URLRequest?) -> Void) {
        let ok = n.url.map { u in bron.mag(u) || (!bron.proef && u.scheme == "https" && [".amazonaws.com", ".cloudfront.net"].contains { u.host?.hasSuffix($0) == true }) } ?? false
        if ok { h(n) } else { fout = Fout("De audio verwijst naar een onverwacht adres."); h(nil) }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler h: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { if fout == nil { fout = [403, 404, 410].contains(code) ? Fout("De audio is er niet meer.", .weg) : Fout("De audio kon niet worden opgehaald (\(code)).") }; h(.cancel); return }
        verwacht = r.expectedContentLength; h(.allow)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        do { try naar.write(contentsOf: d); gehad += Int64(d.count); if verwacht > 0, case let v = Double(gehad) / Double(verwacht), v - gemeld > 0.02 { gemeld = v; voortgang(v) } }
        catch { fout = Fout("De audio kon niet worden doorgegeven."); dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let f = fout ?? e { c?.resume(throwing: f) }
        else if gehad == 0 || (verwacht > 0 && gehad != verwacht) { c?.resume(throwing: Fout("De audio kwam niet volledig binnen.")) }
        else { c?.resume(returning: gehad) }
        c = nil
    }
}

final class Ontvangst: NSObject, NSXPCListenerDelegate {
    func listener(_ l: NSXPCListener, shouldAcceptNewConnection v: NSXPCConnection) -> Bool {
        let d = Dienst(); d.lijn = v
        v.exportedInterface = NSXPCInterface(with: Ophaaldienst.self); v.exportedObject = d; v.remoteObjectInterface = NSXPCInterface(with: Ophaalklant.self)
        v.invalidationHandler = { [weak d] in d?.stop() }; v.interruptionHandler = v.invalidationHandler
        v.resume(); return true
    }
}
signal(SIGPIPE, SIG_IGN)
let ontvangst = Ontvangst(), luisteraar = NSXPCListener.service()
luisteraar.delegate = ontvangst; luisteraar.resume()
