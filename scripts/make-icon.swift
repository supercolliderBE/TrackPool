// Renders the TrackPool app icon (vinyl record dropping into a pool) and writes Resources/AppIcon.icns.
// Run: swift scripts/make-icon.swift   (from the project root)
import AppKit

let S: CGFloat = 1024
func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func grad(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}

// Tile: macOS icon grid, 824pt squircle-ish rounded rect with drop shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.45))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x120A26)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
// Night-sky to deep-water gradient.
ctx.drawLinearGradient(grad([rgb(0x2A1050), rgb(0x16103A), rgb(0x062F44), rgb(0x03404F)], [0, 0.45, 0.62, 1]),
                       start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Glow behind the record.
ctx.drawRadialGradient(grad([rgb(0xFF2E88, 0.45), rgb(0xFF2E88, 0)]),
                       startCenter: CGPoint(x: 512, y: 600), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 600), endRadius: 400, options: [])

// Pool surface + ripples.
let waterY: CGFloat = 330
ctx.drawRadialGradient(grad([rgb(0x29F3FF, 0.35), rgb(0x29F3FF, 0)]),
                       startCenter: CGPoint(x: 512, y: waterY), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: waterY), endRadius: 330, options: [])
for (i, w) in [720, 560, 410, 270].enumerated() {
    let w = CGFloat(w), h = w * 0.24
    ctx.setStrokeColor(rgb(0x5FF6FF, 0.22 + 0.18 * CGFloat(i)))
    ctx.setLineWidth(10 - CGFloat(i))
    ctx.strokeEllipse(in: CGRect(x: 512 - w / 2, y: waterY - h / 2, width: w, height: h))
}

// Vinyl record, dipping into the water.
let c = CGPoint(x: 512, y: 590), R: CGFloat = 255
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -30), blur: 40, color: rgb(0x000000, 0.6))
ctx.setFillColor(rgb(0x0C0C10)); ctx.fillEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
ctx.restoreGState()
// Grooves.
var r: CGFloat = 112
while r < R - 8 {
    ctx.setStrokeColor(rgb(0xFFFFFF, r.truncatingRemainder(dividingBy: 40) < 7 ? 0.10 : 0.045))
    ctx.setLineWidth(2)
    ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    r += 7
}
// Sheen: two opposite light wedges.
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)); ctx.clip()
for base in [CGFloat.pi * 0.25, CGFloat.pi * 1.25] {
    let p = CGMutablePath(); p.move(to: c)
    p.addArc(center: c, radius: R, startAngle: base - 0.28, endAngle: base + 0.28, clockwise: false); p.closeSubpath()
    ctx.addPath(p); ctx.setFillColor(rgb(0xB8F8FF, 0.10)); ctx.fillPath()
}
ctx.restoreGState()
// Rim highlight.
ctx.setStrokeColor(rgb(0xFFFFFF, 0.18)); ctx.setLineWidth(3)
ctx.strokeEllipse(in: CGRect(x: c.x - R + 2, y: c.y - R + 2, width: 2 * R - 4, height: 2 * R - 4))
// Label.
let L: CGFloat = 98
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: c.x - L, y: c.y - L, width: 2 * L, height: 2 * L)); ctx.clip()
ctx.drawLinearGradient(grad([rgb(0xFF2E88), rgb(0xFF8A00)]),
                       start: CGPoint(x: c.x - L, y: c.y + L), end: CGPoint(x: c.x + L, y: c.y - L), options: [])
ctx.restoreGState()
ctx.setStrokeColor(rgb(0x000000, 0.25)); ctx.setLineWidth(4)
ctx.strokeEllipse(in: CGRect(x: c.x - 62, y: c.y - 62, width: 124, height: 124))
ctx.setFillColor(rgb(0x0C0C10)); ctx.fillEllipse(in: CGRect(x: c.x - 13, y: c.y - 13, width: 26, height: 26))

// Water in front of the record's lower edge: translucent band so it looks submerged.
let front = CGMutablePath()
front.addEllipse(in: CGRect(x: 512 - 360, y: waterY - 86, width: 720, height: 172))
front.addRect(CGRect(x: 100, y: 100, width: 824, height: waterY - 100))
ctx.saveGState()
ctx.addPath(front); ctx.clip()
ctx.drawLinearGradient(grad([rgb(0x0A6A7A, 0.80), rgb(0x03404F, 0.95)]),
                       start: CGPoint(x: 512, y: waterY + 86), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()
for (i, w) in [520, 330].enumerated() {
    let w = CGFloat(w), h = w * 0.24
    ctx.setStrokeColor(rgb(0x9AFBFF, 0.55 + 0.25 * CGFloat(i))); ctx.setLineWidth(6)
    ctx.strokeEllipse(in: CGRect(x: 512 - w / 2, y: waterY - 20 - h / 2, width: w, height: h))
}
ctx.restoreGState()

// Write PNGs at every iconset size, then iconutil.
let master = ctx.makeImage()!
let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set); try! fm.createDirectory(at: set, withIntermediateDirectories: true)
func write(_ px: Int, _ name: String) {
    let c2 = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c2.interpolationQuality = .high
    c2.draw(master, in: CGRect(x: 0, y: 0, width: px, height: px))
    let rep = NSBitmapImageRep(cgImage: c2.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
}
for s in [16, 32, 128, 256, 512] { write(s, "icon_\(s)x\(s).png"); write(s * 2, "icon_\(s)x\(s)@2x.png") }
try! fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
try! NSBitmapImageRep(cgImage: master).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "✓ Resources/AppIcon.icns" : "iconutil failed")
