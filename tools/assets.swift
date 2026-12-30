// Cuts the rendered layers to size, softens the shadows and makes the app icon.
// The renders are named <model>-<color>-off.png, <model>-shadow.png, <model>-glass.png, homeview-light.png, and <model>-light0.png to light2.png for the others. The icon needs mini-white-on.png.
// Usage: swift tools/assets.swift <folder with renders> <Resources folder>
import AppKit

let source = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
/// Part of the picture around the point where the speaker stands, in mm. SpeakersArt uses the same numbers.
let parts: [String: (side: CGFloat, below: CGFloat, above: CGFloat)] = ["mini": (90, 32, 98), "homepod": (112, 36, 186), "homeview": (116, 36, 190)]
let frame: CGFloat = 260, floorAt = 130 - 84 * cos(13 * CGFloat.pi / 180)           // the floor point above the lower edge of a render

func canvas(_ w: Int, _ h: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSGraphicsContext.current!.imageInterpolation = .high
    draw(); NSGraphicsContext.restoreGraphicsState(); return r
}
func save(_ r: NSBitmapImageRep, _ name: String) { try! r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name)) }
func load(_ name: String) -> (NSImage, CGFloat) {
    let r = NSBitmapImageRep(data: try! Data(contentsOf: source.appendingPathComponent(name + ".png")))!, i = NSImage(size: NSSize(width: r.pixelsWide, height: r.pixelsHigh))
    i.addRepresentation(r); return (i, CGFloat(r.pixelsWide) / frame)
}
/// HEIC keeps the transparency and is about ten times smaller than PNG.
func pack(_ r: NSBitmapImageRep, _ name: String) {
    let d = CGImageDestinationCreateWithURL(out.appendingPathComponent(name + ".heic") as CFURL, "public.heic" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, r.cgImage!, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary); precondition(CGImageDestinationFinalize(d))
}
func layer(_ model: String, _ look: String) -> NSBitmapImageRep {
    let (i, k) = load("\(model)-\(look)"), p = parts[model]!
    let box = NSRect(x: (frame / 2 - p.side) * k, y: (floorAt - p.below) * k, width: 2 * p.side * k, height: (p.below + p.above) * k), w = Int(box.width), h = Int(box.height)
    let r = canvas(w, h) { i.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: box, operation: .copy, fraction: 1) }
    guard look == "shadow" else { return r }
    // A real shadow never quite ends. Here it fades out before the edge of the picture.
    let reach: CGFloat = model == "mini" ? 84 : 106
    for y in 0..<h { for x in 0..<w {
        let dx = (CGFloat(x) / k - p.side) / reach, dy = (CGFloat(h - y) / k - p.below) / (reach * 0.32), d = min(1, (dx * dx + dy * dy).squareRoot()), fade = pow(1 - d * d, 1.5)
        let a = r.bitmapData! + y * r.bytesPerRow + x * 4; let v = UInt8(CGFloat(a[3]) * fade * 0.85); a[0] = 0; a[1] = 0; a[2] = 0; a[3] = v
    } }
    return r
}
for f in try! FileManager.default.contentsOfDirectory(atPath: source.path) where f.hasSuffix(".png") {
    let name = String(f.dropLast(4)), at = name.firstIndex(of: "-")!, look = String(name[name.index(after: at)...]), r = layer(String(name[..<at]), look)
    if look.hasSuffix("-on") { continue }
    if !look.hasPrefix("light") { pack(r, name); continue }
    // The shares of the colours must stay exact, so this one is a PNG on black. Values below 3 of 255 are noise.
    for i in 0..<r.pixelsWide * r.pixelsHigh { let p = r.bitmapData! + i / r.pixelsWide * r.bytesPerRow + i % r.pixelsWide * 4; if max(p[0], p[1], p[2]) < 3 { p[0] = 0; p[1] = 0; p[2] = 0 }; p[3] = 255 }
    save(r, name + ".png")
}

func image(_ r: NSBitmapImageRep) -> NSImage { let i = NSImage(size: NSSize(width: r.pixelsWide, height: r.pixelsHigh)); i.addRepresentation(r); return i }
guard FileManager.default.fileExists(atPath: source.appendingPathComponent("mini-white-on.png").path) else { print("no icon: mini-white-on.png is missing"); exit(0) }
let body = image(layer("mini", "white-on")), shadow = image(layer("mini", "shadow"))
func icon(_ side: Int) -> NSBitmapImageRep {
    canvas(side, side) {
        let k = CGFloat(side) / 1024, plate = NSBezierPath(roundedRect: NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k), xRadius: 186 * k, yRadius: 186 * k)
        NSGradient(starting: NSColor(srgbRed: 0.80, green: 0.82, blue: 0.85, alpha: 1), ending: NSColor(srgbRed: 0.97, green: 0.975, blue: 0.98, alpha: 1))!.draw(in: plate, angle: 90)
        plate.addClip()
        let mm = 5.9 * k, p = parts["mini"]!, box = NSRect(x: 512 * k - p.side * mm, y: 268 * k - p.below * mm, width: 2 * p.side * mm, height: (p.below + p.above) * mm)
        shadow.draw(in: box); body.draw(in: box)
    }
}
let set = out.appendingPathComponent("AppIcon.iconset"); try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] { save(icon(n), "AppIcon.iconset/icon_\(n)x\(n).png"); save(icon(n * 2), "AppIcon.iconset/icon_\(n)x\(n)@2x.png") }
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try? FileManager.default.createDirectory(at: out.appendingPathComponent("../docs"), withIntermediateDirectories: true); save(icon(512), "../docs/icon.png")
try! FileManager.default.removeItem(at: set)
