import Foundation

/// Wat de app vraagt aan het onderdeel dat op je eigen netwerk naar de iPhone luistert. Dat onderdeel begint zelf nooit een verbinding en kan niet bij de kluis.
@objc protocol Ontvangdienst {
    /// Antwoordt pas als het luisteren stopt; met een tekst als het misging.
    func luister(_ geheim: Data, gestopt: @escaping (String?) -> Void)
}
/// De app beslist over alles wat binnenkomt.
@objc protocol Ontvangklant {
    func contact()
    func vindbaar(_ ja: Bool)
    func begin(_ vraag: Data, antwoord: @escaping (UInt8, Int64) -> Void)
    func stuk(_ som: Data, vanaf: Int64, _ d: Data, antwoord: @escaping (Bool) -> Void)
    func einde(_ som: Data, antwoord: @escaping (UInt8) -> Void)
    /// Tekst voor de iPhone. Die is al dichtgemaakt voor dat ene toestel; het onderdeel zelf kan er niets mee.
    func lees(_ vraag: Data, antwoord: @escaping (Data?) -> Void)
}
