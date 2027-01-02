// swift-tools-version: 6.0
// GesprekkenKit: kluis, database, versleutelde audio en het postvak. Gedeeld door de app en de importeur.
import PackageDescription

let package = Package(
    name: "GesprekkenKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "GesprekkenKit", targets: ["GesprekkenKit"]),
        // Alleen opnemen, dichtmaken en inleveren. Kan niets openen; dit is alles wat de iPhone krijgt.
        .library(name: "Inleveren", targets: ["Inleveren"]),
        // De versleutelde lijn tussen iPhone en Mac. Kan ook niets openen.
        .library(name: "Overdracht", targets: ["Overdracht"]),
        // De tekst van gesprekken voor de iPhone. Weet niets van de kluis, het wachtwoord of geluid.
        .library(name: "Teruglezen", targets: ["Teruglezen"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift", exact: "4.19.0"),
    ],
    targets: [
        .target(name: "CArgon2", path: "Sources/CArgon2", exclude: ["LICENSE"]),
        .target(name: "Inleveren", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .target(name: "Teruglezen"),
        .target(name: "Overdracht", dependencies: ["Inleveren", "Teruglezen"]),
        .target(name: "GesprekkenKit", dependencies: ["Inleveren", "Teruglezen", "CArgon2", .product(name: "SQLCipher", package: "SQLCipher.swift")],
            // Het echofilter rekent in blokken; zonder optimalisatie houdt dat de microfoon niet bij.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "GesprekkenKitTests", dependencies: ["GesprekkenKit", "Overdracht"]),
    ],
    swiftLanguageModes: [.v5]
)
