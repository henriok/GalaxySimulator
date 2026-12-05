#!/usr/bin/env swift
// Generates macOS icon assets and preserves a full-bleed PNG master.
// Usage: swift scripts/make-app-icon.swift <artwork> <AppIcon.appiconset> <preview.png>
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}
let args = CommandLine.arguments
guard args.count == 4 else { fail("usage: make-app-icon.swift <artwork> <AppIcon.appiconset> <preview.png>") }
let sourceURL = URL(fileURLWithPath: args[1])
let iconSet = URL(fileURLWithPath: args[2])
let previewURL = URL(fileURLWithPath: args[3])
guard iconSet.pathExtension == "appiconset" else { fail("output must be an appiconset") }
guard let image = NSImage(contentsOf: sourceURL),
      let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fail("cannot read artwork") }
guard source.width == source.height, source.width >= 1024 else { fail("artwork must be square and at least 1024 pixels") }
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func context(_ side: Int) -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
let probe = context(source.width)
probe.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
let pixels = probe.data!.assumingMemoryBound(to: UInt8.self)
for index in stride(from: 3, to: source.width * source.height * 4, by: 4) where pixels[index] < 250 {
    fail("artwork must be opaque and full-bleed")
}
// A superellipse approximates the continuous corners of a macOS icon tile.
func tile(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    for step in 0...720 {
        let angle = Double(step) / 720 * 2 * .pi
        let c = cos(angle), s = sin(angle)
        let point = CGPoint(x: rect.midX + rect.width / 2 * copysign(pow(abs(c), 0.4), c),
                            y: rect.midY + rect.height / 2 * copysign(pow(abs(s), 0.4), s))
        step == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.closeSubpath()
    return path
}
func png(_ image: CGImage) -> Data {
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { fail("PNG encoding failed") }
    return data
}
func render(_ side: Int) -> Data {
    let cg = context(side)
    cg.interpolationQuality = .high
    let scale = CGFloat(side) / 1024
    let rect = CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let shape = tile(in: rect)
    if side >= 64 {
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale,
                     color: CGColor(gray: 0, alpha: 0.3))
        cg.addPath(shape)
        cg.setFillColor(CGColor(gray: 0, alpha: 1))
        cg.fillPath()
        cg.restoreGState()
    }
    cg.addPath(shape)
    cg.clip()
    cg.draw(source, in: rect)
    return png(cg.makeImage()!)
}
let files = FileManager.default
do {
    let master = URL(fileURLWithPath: "mac/icons/GalaxySimulator-source.png")
    try files.createDirectory(at: master.deletingLastPathComponent(), withIntermediateDirectories: true)
    if sourceURL.standardizedFileURL != master.standardizedFileURL { try png(source).write(to: master) }
    try files.createDirectory(at: iconSet, withIntermediateDirectories: true)
    for name in try files.contentsOfDirectory(atPath: iconSet.path) where name.hasPrefix("icon_") && name.hasSuffix(".png") {
        try files.removeItem(at: iconSet.appendingPathComponent(name))
    }
    var images: [[String: String]] = []
    for points in [16, 32, 128, 256, 512] {
        for factor in [1, 2] {
            let name = "icon_\(points)x\(points)@\(factor)x.png"
            try render(points * factor).write(to: iconSet.appendingPathComponent(name))
            images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(factor)x", "filename": name])
        }
    }
    let manifest: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        .write(to: iconSet.appendingPathComponent("Contents.json"))
    try files.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try render(1024).write(to: previewURL)
} catch { fail(error.localizedDescription) }
print("Generated \(iconSet.path)")
