import Foundation

struct Fout: LocalizedError { let tekst: String, soort: Ophaalfout; init(_ t: String, _ s: Ophaalfout = .anders) { tekst = t; soort = s }; var errorDescription: String? { tekst } }

/// Waar een bron staat en wat er mag: alleen deze adressen en alleen deze leesopdrachten.
struct Bron {
    let id: String, naam: String, mcp: URL, aanmeld: URL, middel: String, domein: String, rechten: [String], opdrachten: Set<String>
    var proef = false
    private static let alle = [
        Bron(id: "krisp", naam: "Krisp", mcp: URL(string: "https://mcp.krisp.ai/mcp")!, aanmeld: URL(string: "https://mcp.krisp.ai")!, middel: "https://mcp.krisp.ai", domein: "krisp.ai",
             rechten: ["user::me::read", "user::meetings::list", "user::meetings:metadata::read", "user::meetings:notes::read", "user::meetings:transcripts::read"], opdrachten: ["search_meetings", "get_multiple_documents", "list_folders"]),
        Bron(id: "granola", naam: "Granola", mcp: URL(string: "https://mcp.granola.ai/mcp")!, aanmeld: URL(string: "https://mcp-auth.granola.ai")!, middel: "https://mcp.granola.ai/mcp", domein: "granola.ai",
             rechten: ["openid", "email", "offline_access"], opdrachten: ["search_meetings", "get_meetings", "get_meeting_transcript"])]

    static func van(_ n: String) throws -> Bron {
        let d = n.split(separator: "@", maxSplits: 1).map(String.init)
        guard let b = alle.first(where: { $0.id == d.first }) else { throw Fout("Onbekende bron.") }
        guard d.count == 2 else { return b }
        #if DEBUG
        // Alleen om te testen: een nepserver op deze Mac.
        if let u = URL(string: d[1]), u.host == "127.0.0.1" { return Bron(id: b.id, naam: b.naam, mcp: u.appendingPathComponent("mcp"), aanmeld: u, middel: b.middel, domein: b.domein, rechten: b.rechten, opdrachten: b.opdrachten, proef: true) }
        #endif
        throw Fout("Onbekende bron.")
    }
    func mag(_ u: URL) -> Bool {
        if proef { return u.host == "127.0.0.1" }
        guard u.scheme == "https", let h = u.host else { return false }
        return h == domein || h.hasSuffix("." + domein)
    }
}
