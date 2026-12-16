#!/usr/bin/env swift
// Draws the .gspack document icon (a page with a folded corner and a star field) and writes StarPack.icns.
// Usage: swift scripts/make-pack-icon.swift <output.icns>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "StarPack.icns")
let set = FileManager.default.temporaryDirectory.appendingPathComponent("StarPack-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func draw(_ side: Int) -> Data {
    let s = CGFloat(side)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // Page: 0.70 wide, 0.86 tall, folded top-right corner.
    let w = s * 0.70, h = s * 0.86, x0 = (s - w) / 2, y0 = (s - h) / 2, fold = s * 0.18, r = s * 0.035
    let page = CGMutablePath()
    page.move(to: CGPoint(x: x0 + r, y: y0))
    page.addLine(to: CGPoint(x: x0 + w - r, y: y0))
    page.addQuadCurve(to: CGPoint(x: x0 + w, y: y0 + r), control: CGPoint(x: x0 + w, y: y0))
    page.addLine(to: CGPoint(x: x0 + w, y: y0 + h - fold))
    page.addLine(to: CGPoint(x: x0 + w - fold, y: y0 + h))
    page.addLine(to: CGPoint(x: x0 + r, y: y0 + h))
    page.addQuadCurve(to: CGPoint(x: x0, y: y0 + h - r), control: CGPoint(x: x0, y: y0 + h))
    page.addLine(to: CGPoint(x: x0, y: y0 + r))
    page.addQuadCurve(to: CGPoint(x: x0 + r, y: y0), control: CGPoint(x: x0, y: y0))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(page)
    ctx.setFillColor(NSColor(red: 0.05, green: 0.06, blue: 0.14, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    // Galaxy glow and stars, clipped to the page.
    ctx.saveGState()
    ctx.addPath(page); ctx.clip()
    let centre = CGPoint(x: s * 0.5, y: s * 0.52)
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(red: 0.55, green: 0.45, blue: 0.95, alpha: 0.75).cgColor,
        NSColor(red: 0.20, green: 0.25, blue: 0.60, alpha: 0.25).cgColor,
        NSColor(red: 0.05, green: 0.06, blue: 0.14, alpha: 0).cgColor] as CFArray, locations: [0, 0.45, 1])!
    ctx.saveGState()
    ctx.translateBy(x: centre.x, y: centre.y); ctx.rotate(by: 0.5); ctx.scaleBy(x: 1, y: 0.38)
    ctx.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: s * 0.36, options: [])
    ctx.restoreGState()
    var seed: UInt64 = 42
    func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
    let colors = [NSColor(red: 0.75, green: 0.82, blue: 1, alpha: 1), .white, NSColor(red: 1, green: 0.85, blue: 0.6, alpha: 1),
                  NSColor(red: 1, green: 0.65, blue: 0.5, alpha: 1)]
    for i in 0..<(side >= 128 ? 140 : 40) {
        let p = CGPoint(x: x0 + random() * w, y: y0 + random() * h)
        let size = max(0.6, s * (0.004 + 0.012 * pow(random(), 4)))
        ctx.setFillColor(colors[i % colors.count].withAlphaComponent(0.6 + 0.4 * random()).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
    }
    ctx.restoreGState()
    // Fold.
    let flap = CGMutablePath()
    flap.move(to: CGPoint(x: x0 + w - fold, y: y0 + h))
    flap.addLine(to: CGPoint(x: x0 + w - fold, y: y0 + h - fold))
    flap.addLine(to: CGPoint(x: x0 + w, y: y0 + h - fold))
    flap.closeSubpath()
    ctx.addPath(flap)
    ctx.setFillColor(NSColor(red: 0.32, green: 0.36, blue: 0.62, alpha: 1).cgColor)
    ctx.fillPath()
    // Label band.
    if side >= 64 {
        let band = CGRect(x: x0, y: y0 + h * 0.08, width: w, height: h * 0.16)
        ctx.setFillColor(NSColor(red: 0.42, green: 0.36, blue: 0.9, alpha: 0.9).cgColor)
        ctx.fill(band)
        let text = NSAttributedString(string: "GSPACK", attributes: [
            .font: NSFont.systemFont(ofSize: s * 0.085, weight: .heavy), .foregroundColor: NSColor.white, .kern: s * 0.006])
        let size = text.size()
        text.draw(at: CGPoint(x: band.midX - size.width / 2, y: band.midY - size.height / 2))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try draw(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try draw(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", set.path, "-o", output.path]
try process.run(); process.waitUntilExit()
try? FileManager.default.copyItem(at: set.appendingPathComponent("icon_512x512@2x.png"),
                                  to: output.deletingPathExtension().appendingPathExtension("png"))
try? FileManager.default.removeItem(at: set)
exit(process.terminationStatus)
