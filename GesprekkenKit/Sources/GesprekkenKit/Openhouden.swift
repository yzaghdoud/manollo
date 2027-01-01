import Foundation

/// Hoe lang de kluis na ontgrendelen open mag blijven, ook als het scherm op slot gaat of de Mac slaapt.
/// Telt met een klok die tijdens slaap doorloopt en niet verandert als iemand de tijd van de Mac terugzet. Er komt niets op schijf: na afsluiten is het wachtwoord weer nodig.
public struct Openhouden: Sendable {
    public static let keuzes = [0, 8, 12]
    public private(set) var uren: Int
    private var sinds: ContinuousClock.Instant?
    /// Het scherm zit op slot of de Mac slaapt.
    public var weg = false
    public init(uren: Int) { self.uren = Self.keuzes.contains(uren) ? uren : 0 }
    public mutating func kies(_ n: Int) { uren = Self.keuzes.contains(n) ? n : 0 }
    public mutating func geopend(_ nu: ContinuousClock.Instant = .now) { sinds = nu; weg = false }
    public mutating func dicht() { sinds = nil }
    /// Hoe lang nog. Nil als de gewone regels gelden.
    public func rest(_ nu: ContinuousClock.Instant = .now) -> Duration? {
        guard uren > 0, let sinds else { return nil }
        let r = Duration.seconds(uren * 3600) - (nu - sinds); return r > .zero ? r : nil
    }
    /// Of de kluis nu op slot moet. `stil` is hoe lang er niets is gedaan.
    public func moetDicht(stil: TimeInterval, na minuten: Int, _ nu: ContinuousClock.Instant = .now) -> Bool { rest(nu) == nil && (weg || stil > Double(minuten * 60)) }
}
