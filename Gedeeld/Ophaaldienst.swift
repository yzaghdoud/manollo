import Foundation

/// Wat de app vraagt aan het enige onderdeel dat internet op mag. Dat onderdeel kan zelf niet bij de kluis.
@objc protocol Ophaaldienst {
    /// Inloggen in de browser. Geeft het aanmeldbewijs terug; de app bewaart dat verzegeld naast de kluis.
    func verbind(_ bron: String, antwoord: @escaping (Data?, String?) -> Void)
    /// Eén leesopdracht. Terug: de tekstblokken als JSON-lijst, of een fout met zijn soort.
    func roep(_ bron: String, bewijs: Data, opdracht: String, waarden: Data, antwoord: @escaping (Data?, String?, Int) -> Void)
    /// Audio gaat rechtstreeks door een pijp naar de app en komt nergens op schijf. Terug: aantal bytes, of een fout met zijn soort.
    func audio(_ bron: String, adres: String, naar: FileHandle, antwoord: @escaping (Int64, String?, Int) -> Void)
    func stop()
}
@objc protocol Ophaalklant {
    func open(_ adres: URL)
    /// Het bewijs wordt onderweg vernieuwd; het oude is dan niets meer waard.
    func vernieuwd(_ bron: String, bewijs: Data, gezien: @escaping () -> Void)
    func voortgang(_ deel: Double)
}
enum Ophaalfout: Int { case anders = 0, verlopen, weg, gestopt, geweigerd }
