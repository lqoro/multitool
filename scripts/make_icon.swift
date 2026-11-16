// Draws the app icon and writes an .iconset folder. Usage: swift make_icon.swift <out.iconset>
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let size = CGFloat(pixels)
    let inset = size * 0.1
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.13, green: 0.15, blue: 0.22, alpha: 1), NSColor(red: 0.05, green: 0.06, blue: 0.1, alpha: 1)])!
        .draw(in: shape, angle: -90)
    // A 3x3 grid of dots, one lit: many tools, one picked.
    let cell = rect.width / 5
    let colors: [NSColor] = [.systemPurple, .systemPink, .systemOrange, .systemRed, .systemTeal, .systemBlue, .systemGray, .systemGreen, .systemYellow]
    for row in 0..<3 {
        for column in 0..<3 {
            let index = row * 3 + column
            let dot = NSRect(x: rect.minX + cell * (CGFloat(column) + 1) + cell * 0.14,
                             y: rect.minY + cell * (CGFloat(2 - row) + 1) + cell * 0.14,
                             width: cell * 0.72, height: cell * 0.72)
            colors[index].withAlphaComponent(index == 4 ? 1 : 0.85).setFill()
            NSBezierPath(roundedRect: dot, xRadius: dot.width * 0.3, yRadius: dot.width * 0.3).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try render(points * scale).write(to: outDir.appendingPathComponent(name))
}
