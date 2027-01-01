// swift-tools-version: 6.0
// Lokaal uitschrijven. TranscribeCpp en Motor.xcframework komen ongewijzigd uit transcribe.cpp 0.6.0 (MIT), de motor van Handy.
import PackageDescription

let package = Package(
    name: "Spraak",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Spraak", targets: ["Spraak"])],
    targets: [
        .binaryTarget(name: "CTranscribe", path: "Motor.xcframework"),
        .target(name: "TranscribeCpp", dependencies: ["CTranscribe"], linkerSettings: [
            .linkedLibrary("c++"), .linkedLibrary("z"), .linkedFramework("Accelerate"), .linkedFramework("Foundation"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
        ]),
        .target(name: "Spraak", dependencies: ["TranscribeCpp"]),
        // Alleen om te meten, niet in de app.
        .executableTarget(name: "spraakproef", dependencies: ["Spraak"]),
        .testTarget(name: "SpraakTests", dependencies: ["Spraak"]),
    ],
    swiftLanguageModes: [.v5]
)
