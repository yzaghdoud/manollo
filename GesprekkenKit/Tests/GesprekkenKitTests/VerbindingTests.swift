import Testing
import Foundation
@testable import GesprekkenKit

@Test func extensieIsEenGeldigeZip() throws {
    let map = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: map, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: map) }
    let hulp = "/Applications/Yaël's map/Gesprekken testversie.app/Contents/Helpers/gesprekken-claude", f = map.appendingPathComponent("g.mcpb")
    try Claudeextensie.maak(naam: "Gesprekken testversie", versie: "0.9.0", hulp: hulp, icoon: Data([1, 2, 3])).write(to: f)
    func doe(_ p: String, _ a: [String]) throws -> Int32 { let x = Process(); x.executableURL = URL(fileURLWithPath: p); x.arguments = a; x.standardOutput = FileHandle.nullDevice; x.standardError = FileHandle.nullDevice; try x.run(); x.waitUntilExit(); return x.terminationStatus }
    #expect(try doe("/usr/bin/unzip", ["-tq", f.path]) == 0); #expect(try doe("/usr/bin/unzip", ["-q", f.path, "-d", map.appendingPathComponent("u").path]) == 0)
    let u = map.appendingPathComponent("u"), m = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: u.appendingPathComponent("manifest.json"))) as? [String: Any])
    let s = try #require(m["server"] as? [String: Any]), c = try #require(s["mcp_config"] as? [String: Any]); #expect(c["command"] as? String == hulp && c["args"] as? [String] == ["extensie"] && m["name"] as? String == "gesprekken-testversie" && m["version"] as? String == "0.9.0")
    #expect(FileManager.default.isExecutableFile(atPath: u.appendingPathComponent(s["entry_point"] as! String).path)); #expect(try Data(contentsOf: u.appendingPathComponent("icon.png")) == Data([1, 2, 3])); #expect(try doe("/bin/sh", ["-n", u.appendingPathComponent("start").path]) == 0)
}

@Test func verbindingZegtWatErMist() {
    var v = Verbindingscontrole(); v.stand = .lezen
    #expect(v.app.uitkomst == .niet && v.app.doe == .installeer && v.app.tekst.contains("Nog niet aangesloten")); #expect(v.code.doe == .kopieer)
    v.aanwezig = false; #expect(v.app.tekst.contains("staat niet op deze Mac")); v.aanwezig = true
    v.vastePlek = false; #expect(v.app.tekst.contains("Programma's") && v.app.doe == .niets && v.code.tekst.contains("Programma's")); v.vastePlek = true
    v.poort = false; #expect(v.app.tekst.contains("opnieuw") && v.app.uitkomst == .niet); v.poort = true
    v.laatst = [.app: "gisteren om 10:00"]; #expect(v.app.tekst.contains("Claude is open, maar niet verbonden")); v.open = false; #expect(v.app.tekst.contains("Claude is niet open. Laatst verbonden: gisteren")); v.open = true
    v.ander = true; #expect(v.app.tekst.contains("oudere versie")); v.ander = false
    v.nu = [.init(naam: "claude-ai", extensie: true), .init(naam: "claude-code", extensie: false)]; #expect(v.app.uitkomst == .goed && v.code.uitkomst == .goed && v.app.doe == .niets)
    v.stand = .uit; #expect(v.app.uitkomst == .letop && v.app.tekst.contains("nog niets zien")); v.stand = .lezen
    v.nu = [.init(naam: "claude-ai", extensie: false)]; #expect(v.app.uitkomst == .goed && v.app.tekst.contains("configuratiebestand")); #expect(v.code.uitkomst == .niet); v.nu.append(.init(naam: "claude-ai", extensie: true)); #expect(v.app.uitkomst == .letop && v.app.tekst.contains("Dubbel"))
    #expect(!Verbindingscontrole.vast("/private/var/folders/x/AppTranslocation/y/d/G.app") && !Verbindingscontrole.vast("/Volumes/G/G.app") && Verbindingscontrole.vast("/Applications/G.app"))
}
