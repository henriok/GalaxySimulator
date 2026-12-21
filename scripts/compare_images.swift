// Compares two PNG screenshots pixel by pixel (no dependencies beyond CoreGraphics).
// Usage: swift scripts/compare_images.swift <a.png> <b.png> [threshold 0-255, default 8]
// Prints the share of pixels whose largest channel difference exceeds the threshold; exits 1 if sizes differ.
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ path: String) -> (width: Int, height: Int, data: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = image.width, height = image.height
    var data = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return (width, height, data)
}

let arguments = CommandLine.arguments
guard arguments.count >= 3, let a = pixels(arguments[1]), let b = pixels(arguments[2]) else {
    print("usage: compare_images.swift a.png b.png [threshold]"); exit(2)
}
let threshold = arguments.count > 3 ? Int(arguments[3]) ?? 8 : 8
guard a.width == b.width, a.height == b.height else { print("size differs: \(a.width)x\(a.height) vs \(b.width)x\(b.height)"); exit(1) }
var changed = 0, maxDelta = 0
var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
for pixel in 0..<(a.width * a.height) {
    var delta = 0
    for channel in 0..<3 { delta = max(delta, abs(Int(a.data[pixel * 4 + channel]) - Int(b.data[pixel * 4 + channel]))) }
    maxDelta = max(maxDelta, delta)
    if delta > threshold {
        changed += 1
        let x = pixel % a.width, y = pixel / a.width
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
}
let share = Double(changed) / Double(a.width * a.height)
let box = changed > 0 ? " in x \(minX)-\(maxX), y \(minY)-\(maxY)" : ""
print(String(format: "%dx%d changed %.4f%% (max delta %d)", a.width, a.height, share * 100, maxDelta) + box)
