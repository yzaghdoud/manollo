import Foundation

/// Neemt een opname van de iPhone aan en legt hem in het postvak. Werkt ook als de kluis op slot is.
public enum Ontvangst {
    /// Of de opname netjes was gestopt.
    @discardableResult public static func neemAan(_ u: URL, plek: Plek) throws -> Inlevering.Soort {
        let k = try Inlevering.kop(u), fm = FileManager.default
        guard k.kluis == Inlevering.kenmerk(try KluisMeta.openbaar(plek)) else { throw Fout("Deze opname is voor een andere kluis gemaakt. Koppel je iPhone opnieuw bij Instellingen, iPhone.") }
        let soort = k.soort == .klaar ? "gsp" : Opnames.lopend, pakket = plek.postvak.appendingPathComponent(k.id + "." + soort), geluid = plek.postvak.appendingPathComponent(k.id + ".gspa")
        // Hij ligt al klaar: dan is er niets te doen.
        if fm.fileExists(atPath: pakket.path), fm.fileExists(atPath: geluid.path) { return k.soort }
        let half = plek.postvak.appendingPathComponent(k.id + ".half"); try? fm.removeItem(at: half)
        try Inlevering.geluid(u, k, naar: half)
        // Eerst het geluid, dan pas het pakket: wat in het postvak ligt, is altijd compleet.
        try? fm.removeItem(at: geluid); try fm.moveItem(at: half, to: geluid)
        try k.pakket.write(to: pakket, options: .atomic)
        return k.soort
    }
}
