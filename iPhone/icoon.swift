// Tekent het pictogram voor de iPhone: swift icoon.swift
import AppKit
let d = "App/Assets.xcassets/AppIcon.appiconset"; var j: [[String: Any]] = []
for naam in ["licht", "donker", "getint"] {
    let r = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let rood = CGColor(srgbRed: 0.784, green: 0.251, blue: 0.122, alpha: 1), wit = CGColor(srgbRed: 1, green: 0.985, blue: 0.965, alpha: 1), zwart = CGColor(srgbRed: 0.09, green: 0.085, blue: 0.08, alpha: 1)
    r.setFillColor(naam == "licht" ? rood : naam == "donker" ? zwart : CGColor(gray: 0, alpha: 1)); r.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    r.setFillColor(naam == "getint" ? CGColor(gray: 0.9, alpha: 1) : naam == "donker" ? CGColor(srgbRed: 0.86, green: 0.33, blue: 0.2, alpha: 1) : wit)
    for (i, h) in [CGFloat(140), 330, 530, 250, 410, 140].enumerated() { let x = 237 + CGFloat(i) * 110; r.addPath(CGPath(roundedRect: CGRect(x: x - 31, y: 512 - h / 2, width: 62, height: h), cornerWidth: 31, cornerHeight: 31, transform: nil)); r.fillPath() }
    try! NSBitmapImageRep(cgImage: r.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(d)/\(naam).png"))
    var e: [String: Any] = ["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "\(naam).png"]
    if naam != "licht" { e["appearances"] = [["appearance": "luminosity", "value": naam == "donker" ? "dark" : "tinted"]] }
    j.append(e)
}
try! JSONSerialization.data(withJSONObject: ["images": j, "info": ["version": 1, "author": "xcode"]], options: .prettyPrinted).write(to: URL(fileURLWithPath: "\(d)/Contents.json"))
