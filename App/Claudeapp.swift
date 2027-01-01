import AppKit
import GesprekkenKit
import UniformTypeIdentifiers

/// De Claude-app op deze Mac, en de extensie die erin hoort. De extensie installeren doe je zelf, in Claude.
enum Claudeapp {
    private static let id = "com.anthropic.claudefordesktop"
    static var plek: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
    static var open: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    private static var hulp: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/gesprekken-claude").path }
    static var opdracht: String { "claude mcp add --scope user \(naam.lowercased().replacingOccurrences(of: " ", with: "-")) -- \"\(hulp)\"" }
    private static var naam: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Manollo" }
    private static var bestandsnaam: String { "\(naam).mcpb" }

    static func maak() throws -> Data {
        guard Verbindingscontrole.vast(Bundle.main.bundlePath) else { throw Fout("Zet Manollo eerst in de map Programma's en open de app daar.") }
        let maat = 256, r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: maat, pixelsHigh: maat, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        if let r { NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSApp.applicationIconImage.draw(in: NSRect(x: 0, y: 0, width: maat, height: maat)); NSGraphicsContext.restoreGraphicsState() }
        return try Claudeextensie.maak(naam: naam, versie: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0", hulp: hulp, icoon: r?.representation(using: .png, properties: [:]))
    }
    /// Een map buiten de afgeschermde map van deze app, want daar mag Claude niet lezen. Er staat alleen de extensie in.
    static func zetKlaar() throws -> URL {
        #if DELEN
        let m = "Gesprekken testversie"
        #else
        let m = "Gesprekken"
        #endif
        guard let thuis = getpwuid(getuid())?.pointee.pw_dir else { throw Fout("De thuismap is niet bereikbaar.") }
        let map = URL(fileURLWithPath: String(cString: thuis)).appendingPathComponent("Library/Application Support/\(m)", isDirectory: true)
        try FileManager.default.createDirectory(at: map, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let u = map.appendingPathComponent(bestandsnaam); try maak().write(to: u, options: .atomic); return u
    }
    @MainActor static func installeer() async throws {
        guard let c = plek else { throw Fout("De Claude-app staat niet op deze Mac.") }
        let u = try zetKlaar()
        do { _ = try await NSWorkspace.shared.open([u], withApplicationAt: c, configuration: .init()) } catch { throw Fout("Claude openen lukte niet. Gebruik Bewaar extensie en open het bestand in Claude.") }
    }
    @MainActor static func bewaar() throws {
        let p = NSSavePanel(); p.nameFieldStringValue = bestandsnaam; if let t = UTType(filenameExtension: "mcpb") { p.allowedContentTypes = [t] }
        guard p.runModal() == .OK, let u = p.url else { return }; try maak().write(to: u, options: .atomic)
    }
}
