import PDFKit
import CoreText
@testable import PDFTools

/// Builds small PDFs in memory for tests.
enum Fixtures {
    /// A document with one page per string, each drawing that string as real (extractable) text.
    static func document(_ texts: [String], size: CGSize = CGSize(width: 612, height: 792), title: String? = nil) throws -> PDFDocument {
        let document = PDFDocument()
        for text in texts {
            let page = try PDFRender.singlePage(size: size) { context in draw(text, in: context, at: CGPoint(x: 72, y: size.height - 120), pointSize: 24) }
            document.insert(page, at: document.pageCount)
        }
        if let title { document.documentAttributes = [PDFDocumentAttribute.titleAttribute: title] }
        // Re-read so every page belongs to a live document, as it does when a file is opened.
        return PDFDocument(data: document.dataRepresentation()!)!
    }

    static func draw(_ text: String, in context: CGContext, at point: CGPoint, pointSize: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, pointSize, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    /// A bitmap with black text on white and no text layer, like a scan.
    static func textImage(_ text: String, width: Int = 1700, height: Int = 600) throws -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 0, alpha: 1)
        draw(text, in: context, at: CGPoint(x: 80, y: height / 2 - 40), pointSize: 110)
        return context.makeImage()!
    }

    /// A noisy colour image, which compresses badly when stored losslessly.
    static func noiseImage(width: Int = 1200, height: Int = 1200) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt32 = 12345
        for index in stride(from: 0, to: bytes.count, by: 4) {
            seed = seed &* 1_103_515_245 &+ 12345
            bytes[index] = UInt8(truncatingIfNeeded: seed >> 16)
            bytes[index + 1] = UInt8(truncatingIfNeeded: seed >> 8)
            bytes[index + 2] = UInt8(truncatingIfNeeded: seed >> 4)
            bytes[index + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDFToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ document: PDFDocument, name: String, in folder: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name).appendingPathExtension("pdf")
        try PDFOps.write(document, to: url, options: options)
        return url
    }

    static func texts(_ document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { (document.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Writes and re-reads, so tests see what is actually in the file.
    static func roundTrip(_ document: PDFDocument) throws -> PDFDocument {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(document, name: "round", in: folder)
        return PDFDocument(data: try Data(contentsOf: url))!
    }
}
