import AppKit
import PDFKit
@testable import ConvertDocTools

enum Fixture {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cdt-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A PNG of the given size with some text drawn on it.
    static func png(_ name: String, in folder: URL, width: Int, height: Int, text: String? = nil, fontSize: CGFloat = 80) throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        if let text {
            (text as NSString).draw(at: NSPoint(x: 40, y: CGFloat(height) / 2), withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.black])
        } else {
            NSColor.systemBlue.setFill()
            NSRect(x: 0, y: 0, width: width / 2, height: height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let url = folder.appendingPathComponent(name)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    static func pdfText(_ url: URL) -> String { PDFDocument(url: url)?.string ?? "" }
}
