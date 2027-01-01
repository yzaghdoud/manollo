import Foundation
import CryptoKit
import Network

/// Wat nodig is om later weer te mogen lezen. Dit onderdeel bewaart het zelf nooit.
struct Bewijs: Codable { var klant: String; var geheim: String?; var token: String; var verversen: String?; var verloopt: Date }
private struct Geweigerd: Error { let code: Int, uitleg: String? }

/// OAuth 2.1 met PKCE in de gewone browser. De app ziet je wachtwoord nooit en vraagt alleen leesrechten.
struct Aanmelding {
    static let poort: UInt16 = 48713
    static let terug = "http://127.0.0.1:\(poort)/callback"
    let bron: Bron, sessie: URLSession

    private struct Meta: Decodable { let authorization_endpoint: URL; let token_endpoint: URL; let registration_endpoint: URL }
    private func meta() async throws -> Meta {
        let m = try await json(Meta.self, URLRequest(url: bron.aanmeld.appendingPathComponent(".well-known/oauth-authorization-server")))
        for u in [m.authorization_endpoint, m.token_endpoint, m.registration_endpoint] where !bron.mag(u) { throw Fout("\(bron.naam) verwijst naar een onverwacht adres.") }
        return m
    }

    func verbind(open: @escaping (URL) -> Void) async throws -> Bewijs {
        do {
            let m = try await meta()
            var r = URLRequest(url: m.registration_endpoint); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["client_name": "Manollo", "redirect_uris": [Self.terug], "grant_types": ["authorization_code", "refresh_token"],
                "response_types": ["code"], "token_endpoint_auth_method": "none", "scope": bron.rechten.joined(separator: " ")] as [String: Any])
            struct K: Decodable { let client_id: String; let client_secret: String? }
            let k = try await json(K.self, r), geheim = Self.toeval(32), staat = Self.toeval(24)
            var c = URLComponents(url: m.authorization_endpoint, resolvingAgainstBaseURL: false)!
            c.queryItems = (c.queryItems ?? []) + [
                .init(name: "response_type", value: "code"), .init(name: "client_id", value: k.client_id), .init(name: "redirect_uri", value: Self.terug),
                .init(name: "scope", value: bron.rechten.joined(separator: " ")), .init(name: "state", value: staat),
                .init(name: "code_challenge", value: Self.base64url(Data(SHA256.hash(data: Data(geheim.utf8))))), .init(name: "code_challenge_method", value: "S256"), .init(name: "resource", value: bron.middel)]
            let adres = c.url!, naam = bron.naam
            let code = try await Terugkoppeling.wacht(poort: Self.poort, staat: staat, naam: naam) { open(adres) }
            return try await token(m, Bewijs(klant: k.client_id, geheim: k.client_secret, token: "", verversen: nil, verloopt: .distantPast), ["grant_type": "authorization_code", "code": code, "redirect_uri": Self.terug, "code_verifier": geheim])
        } catch let f as Geweigerd { throw Fout("\(bron.naam) weigerde de aanmelding (\(f.code))\(f.uitleg.map { ": " + $0 } ?? "").") }
    }

    func ververs(_ b: Bewijs) async throws -> Bewijs {
        let over = Fout("De aanmelding bij \(bron.naam) is verlopen. Verbind opnieuw.", .verlopen)
        guard let r = b.verversen else { throw over }
        do { return try await token(meta(), b, ["grant_type": "refresh_token", "refresh_token": r]) }
        catch let f as Geweigerd {
            if (400..<500).contains(f.code), f.code != 429 { throw over }
            throw Fout("\(bron.naam) is nu niet bereikbaar (\(f.code)). Probeer het later opnieuw.")
        }
    }

    private func token(_ m: Meta, _ b: Bewijs, _ velden: [String: String]) async throws -> Bewijs {
        var r = URLRequest(url: m.token_endpoint), v = velden; r.httpMethod = "POST"; r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        v["client_id"] = b.klant; v["resource"] = bron.middel; if let g = b.geheim { v["client_secret"] = g }
        r.httpBody = Data(v.map { "\($0.key)=\(Self.form($0.value))" }.joined(separator: "&").utf8)
        struct T: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Double? }
        let t = try await json(T.self, r)
        return Bewijs(klant: b.klant, geheim: b.geheim, token: t.access_token, verversen: t.refresh_token ?? b.verversen, verloopt: Date().addingTimeInterval(t.expires_in ?? 3600))
    }
    private func json<T: Decodable>(_ t: T.Type, _ r: URLRequest) async throws -> T {
        let (d, a) = try await sessie.data(for: r), s = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(s) else { throw Geweigerd(code: s, uitleg: (try? JSONSerialization.jsonObject(with: d) as? [String: Any]).flatMap { ($0["error_description"] ?? $0["error"]) as? String }) }
        return try JSONDecoder().decode(T.self, from: d)
    }
    private static func toeval(_ n: Int) -> String { base64url(Data((0..<n).map { _ in UInt8.random(in: 0...255) })) }
    private static func base64url(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    private static func form(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .init(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))! }
}

/// Luistert kort op deze Mac zelf (127.0.0.1) tot de browser terugkomt.
private enum Terugkoppeling {
    static func wacht(poort: UInt16, staat: String, naam: String, open: @escaping () -> Void) async throws -> String {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .init(rawValue: poort)!); p.allowLocalEndpointReuse = true
        let l = try NWListener(using: p), rij = DispatchQueue(label: "terugkoppeling"), een = Eenmalig()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                een.zet { r in l.cancel(); c.resume(with: r) }
                l.stateUpdateHandler = { s in
                    if case .ready = s { open() }
                    if case .failed(let f) = s { een.klaar(.failure(Fout("Terugkomen uit de browser lukt niet: \(f.localizedDescription)"))) }
                }
                l.newConnectionHandler = { v in
                    v.start(queue: rij)
                    v.receive(minimumIncompleteLength: 1, maximumLength: 16384) { d, _, _, _ in
                        let delen = (d.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? "").split(separator: " ")
                        let q = delen.count > 1 ? URLComponents(string: String(delen[1])) : nil
                        func w(_ n: String) -> String? { q?.queryItems?.first { $0.name == n }?.value }
                        // Alles wat niet bij deze aanmelding hoort negeren.
                        let hoort = q?.path == "/callback" && w("state") == staat
                        let tekst = hoort ? (w("code") != nil ? "Gelukt. Je kunt dit venster sluiten en teruggaan naar Manollo." : "\(naam) heeft geen toegang gegeven.") : "Niets te doen."
                        let lijf = "<!doctype html><meta charset=utf-8><title>Manollo</title><body style='font:17px -apple-system;padding:60px;text-align:center'>\(tekst)"
                        v.send(content: Data("HTTP/1.1 \(hoort ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(lijf.utf8.count)\r\nConnection: close\r\n\r\n\(lijf)".utf8), completion: .contentProcessed { _ in
                            v.cancel(); guard hoort else { return }
                            een.klaar(w("code").map { .success($0) } ?? .failure(Fout("\(naam) heeft geen toegang gegeven.")))
                        })
                    }
                }
                l.start(queue: rij)
                rij.asyncAfter(deadline: .now() + 300) { een.klaar(.failure(Fout("Het inloggen duurde te lang. Probeer het opnieuw."))) }
            }
        } onCancel: { een.klaar(.failure(CancellationError())) }
    }
    private final class Eenmalig: @unchecked Sendable {
        private let slot = NSLock(); private var f: ((Result<String, Error>) -> Void)?, al: Result<String, Error>?
        func zet(_ g: @escaping (Result<String, Error>) -> Void) { slot.lock(); if let al { slot.unlock(); g(al) } else { f = g; slot.unlock() } }
        func klaar(_ r: Result<String, Error>) { slot.lock(); let g = f; f = nil; if g == nil, al == nil { al = r }; slot.unlock(); g?(r) }
    }
}
