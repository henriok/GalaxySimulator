// Prints the share of changed pixels per cell of a grid: swift diff_grid.swift a.png b.png [cols rows]
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ path: String) -> (Int, Int, [UInt8]) {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (w, h, buf)
}
let a = pixels(CommandLine.arguments[1]), b = pixels(CommandLine.arguments[2])
let cols = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3])! : 8
let rows = CommandLine.arguments.count > 4 ? Int(CommandLine.arguments[4])! : 6
let (w, h) = (a.0, a.1)
var changed = [Int](repeating: 0, count: cols * rows), total = [Int](repeating: 0, count: cols * rows)
var lumA = [Double](repeating: 0, count: cols * rows), lumB = lumA
for y in 0..<h { for x in 0..<w {
    let i = (y * w + x) * 4, c = (y * rows / h) * cols + x * cols / w
    total[c] += 1
    let d = (0..<3).map { abs(Int(a.2[i + $0]) - Int(b.2[i + $0])) }.max()!
    if d > 8 { changed[c] += 1 }
    lumA[c] += Double(a.2[i]) + Double(a.2[i + 1]) + Double(a.2[i + 2])
    lumB[c] += Double(b.2[i]) + Double(b.2[i + 1]) + Double(b.2[i + 2])
} }
for r in 0..<rows {
    print((0..<cols).map { c in
        let k = r * cols + c
        return String(format: "%3.0f%%(%3.0f>%3.0f)", 100 * Double(changed[k]) / Double(total[k]),
                      lumA[k] / Double(total[k]) / 3, lumB[k] / Double(total[k]) / 3)
    }.joined(separator: " "))
}
