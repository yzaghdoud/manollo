// swift-tools-version: 6.0
// GesprekkenKit: kluis, database, versleutelde audio en het postvak. Gedeeld door de app en de importeur.
import PackageDescription

let package = Package(
    name: "GesprekkenKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "GesprekkenKit", targets: ["GesprekkenKit"])],
    dependencies: [
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift", exact: "4.19.0"),
    ],
    targets: [
        .target(name: "CArgon2", path: "Sources/CArgon2", exclude: ["LICENSE"]),
        .target(name: "GesprekkenKit", dependencies: ["CArgon2", .product(name: "SQLCipher", package: "SQLCipher.swift")],
            // Het echofilter rekent in blokken; zonder optimalisatie houdt dat de microfoon niet bij.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "GesprekkenKitTests", dependencies: ["GesprekkenKit"]),
    ],
    swiftLanguageModes: [.v5]
)
