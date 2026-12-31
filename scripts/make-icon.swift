// Draws the app icon: two windows melting together. Usage: swift scripts/make-icon.swift Resources
import AppKit

let n = 1024
func box(_ x: Double, _ y: Double, _ cx: Double, _ cy: Double, _ w: Double, _ h: Double, _ r: Double) -> Double {
    let dx = abs(x - cx) - w / 2 + r, dy = abs(y - cy) - h / 2 + r
    return hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - r
}
func melt(_ a: Double, _ b: Double, _ k: Double) -> Double {
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k / 4
}
func mix(_ a: [Double], _ b: [Double], _ t: Double) -> [Double] { zip(a, b).map { $0 + ($1 - $0) * min(1, max(0, t)) } }

var px = [UInt8](repeating: 0, count: n * n * 4)
for j in 0..<n { for i in 0..<n {
    let x = Double(i), y = Double(j)
    let tile = box(x, y, 512, 512, 824, 824, 186)
    let cover = min(1, max(0, 0.5 - tile))
    if cover == 0 { continue }
    let u = (x - 100) / 824, v = (y - 100) / 824
    var c = mix(mix([0.06, 0.32, 0.40], [0.98, 0.70, 0.50], u * 0.85 + (1 - v) * 0.25), [0.86, 0.33, 0.42], v * 0.9 * (0.35 + u * 0.65))
    let a = box(x, y, 374, 470, 262, 344, 62), b = box(x, y, 684, 556, 232, 300, 58)
    let goo = melt(a - 26, b - 26, 170)
    c = mix(c, mix(c, [0, 0, 0], 0.35), exp(-max(0, melt(a - 26, box(x, y - 20, 684, 556, 232, 300, 58) - 26, 170)) / 26) * 0.55)
    let g = min(1, max(0, 0.5 - goo))
    let edge = exp(-pow((goo + 5) / 5, 2))
    c = mix(c, mix(mix(c, [1, 1, 1], 0.34), [1, 1, 1], edge * (0.55 + 0.4 * (1 - v))), g)
    let win = min(a, b), s = min(1, max(0, 0.5 - win))
    c = mix(c, a < b ? [1, 1, 1] : [0.10, 0.13, 0.20], s)
    for k in 0..<3 { px[(j * n + i) * 4 + k] = UInt8(min(1, max(0, c[k])) * cover * 255) }
    px[(j * n + i) * 4 + 3] = UInt8(cover * 255)
} }
let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let out = CommandLine.arguments[1]
try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/icon.png"))
