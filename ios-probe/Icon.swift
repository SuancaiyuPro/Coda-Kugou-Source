// SPDX-License-Identifier: GPL-3.0-only
import AppKit
let output = URL(fileURLWithPath: CommandLine.arguments[1])
for n in [2, 3] {
    let size = 60 * n
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(n)
    ctx.scaleBy(x: scale, y: scale)
    ctx.setFillColor(CGColor(red: 0.035, green: 0.085, blue: 0.15, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
    ctx.setLineWidth(4.5)
    ctx.setLineCap(.round)
    let heights: [CGFloat] = [8, 21, 33, 16, 26, 9]
    for (i, h) in heights.enumerated() {
        let x = 12.5 + CGFloat(i) * 7
        ctx.setStrokeColor(CGColor(red: 0.21, green: 0.93 - CGFloat(i)*0.06, blue: 0.77 + CGFloat(i)*0.04, alpha: 1))
        ctx.move(to: CGPoint(x: x, y: 30-h/2))
        ctx.addLine(to: CGPoint(x: x, y: 30+h/2))
        ctx.strokePath()
    }
    try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("AppIcon60x60@\(n)x.png"))
}
