import PDFKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import KitCore

/// A signature image placed on a page. `rect` is in display space.
struct SignaturePlacement: Identifiable {
    let id = UUID()
    let pageIndex: Int
    var rect: CGRect
    let image: CGImage
}

/// Handwriting-style fonts for typed signatures (all ship with macOS).
enum SignatureStyle: String, CaseIterable, Identifiable {
    case snell = "SnellRoundhand"
    case bradley = "BradleyHandITCTT-Bold"
    case savoye = "SavoyeLetPlain"
    case signPainter = "SignPainter-HouseScript"
    case noteworthy = "Noteworthy-Light"
    var id: String { rawValue }
}

enum PDFSign {
    /// A copy with each signature drawn onto its page. Signed pages keep their text and vectors.
    static func signed(_ document: PDFDocument, placements: [SignaturePlacement], progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        guard !placements.isEmpty else { throw ToolError("Place a signature on a page first.") }
        let byPage = Dictionary(grouping: placements, by: \.pageIndex)
        let result = PDFDocument()
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            if let list = byPage[index] {
                result.insert(try PDFRender.overlay(page) { context, size in
                    for placement in list {
                        context.draw(placement.image, in: PageGeometry.drawingRect(placement.rect, in: size))
                    }
                }, at: result.pageCount)
            } else {
                result.insert(try PDFOps.copy(page), at: result.pageCount)
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        result.documentAttributes = document.documentAttributes
        return result
    }

    /// Where a new signature goes: a quarter of the page wide, keeping its proportions, centred on `center`.
    static func defaultRect(imageSize: CGSize, pageSize: CGSize, center: CGPoint = CGPoint(x: 0.5, y: 0.75)) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, pageSize.width > 0, pageSize.height > 0 else { return .zero }
        var width: CGFloat = 0.28
        var height = width * pageSize.width * imageSize.height / (imageSize.width * pageSize.height)
        if height > 0.3 { width *= 0.3 / height; height = 0.3 }
        return CanvasMath.moved(CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height), dx: 0, dy: 0)
    }

    private static func transparentContext(width: Int, height: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: max(width, 1), height: max(height, 1), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ToolError("Could not draw the signature.") }
        return context
    }

    /// Ink strokes (points with a top-left origin) as a tightly cropped transparent image.
    static func drawn(_ strokes: [[CGPoint]], lineWidth: CGFloat = 3, scale: CGFloat = 3) throws -> CGImage {
        let points = strokes.flatMap { $0 }
        guard let first = points.first else { throw ToolError("Draw your signature first.") }
        var bounds = CGRect(origin: first, size: .zero)
        points.forEach { bounds = bounds.union(CGRect(origin: $0, size: .zero)) }
        bounds = bounds.insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        let context = try transparentContext(width: Int(bounds.width * scale), height: Int(bounds.height * scale))
        context.scaleBy(x: scale, y: scale)
        // Flip so the stroke points' top-left origin draws upright.
        context.translateBy(x: -bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(red: 0.05, green: 0.08, blue: 0.25, alpha: 1)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where !stroke.isEmpty {
            context.move(to: stroke[0])
            if stroke.count == 1 { context.addLine(to: stroke[0]) }
            stroke.dropFirst().forEach { context.addLine(to: $0) }
            context.strokePath()
        }
        guard let image = context.makeImage() else { throw ToolError("Could not draw the signature.") }
        return image
    }

    /// `text` set in a handwriting font, as a transparent image.
    static func typed(_ text: String, style: SignatureStyle, pointSize: CGFloat = 120) throws -> CGImage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolError("Type your name first.") }
        let font = CTFontCreateWithName(style.rawValue as CFString, pointSize, nil)
        let color = CGColor(red: 0.05, green: 0.08, blue: 0.25, alpha: 1)
        let attributed = NSAttributedString(string: trimmed, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let pad = pointSize * 0.1
        let context = try transparentContext(width: Int(glyphs.width + 2 * pad), height: Int(glyphs.height + 2 * pad))
        context.textPosition = CGPoint(x: pad - glyphs.minX, y: pad - glyphs.minY)
        CTLineDraw(line, context)
        guard let image = context.makeImage() else { throw ToolError("Could not draw the signature.") }
        return image
    }

    static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ToolError("Could not save the signature.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not save the signature.") }
        return data as Data
    }
}

/// Signatures kept for next time, as PNG files in Application Support.
@MainActor
final class SignatureStore: ObservableObject {
    struct Saved: Identifiable {
        var id: URL { url }
        let url: URL
        let image: CGImage
    }

    @Published private(set) var saved: [Saved] = []
    @Published var error: String?
    let folder: URL

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Multitool/Signatures", isDirectory: true)
    }

    init(folder: URL = SignatureStore.defaultFolder) {
        self.folder = folder
        reload()
    }

    func reload() {
        guard FileManager.default.fileExists(atPath: folder.path) else { saved = []; return }
        do {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
                .filter { $0.pathExtension.lowercased() == "png" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            saved = files.compactMap { url in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                return Saved(url: url, image: image)
            }
        } catch {
            self.error = "Could not read saved signatures: \(error.localizedDescription)"
        }
    }

    func add(_ image: CGImage) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = "\(Int(Date().timeIntervalSince1970 * 1000))"
            try PDFSign.pngData(image).write(to: Output.uniqueURL(in: folder, name: name, ext: "png"))
            reload()
        } catch {
            self.error = "Could not save the signature: \(error.localizedDescription)"
        }
    }

    /// Moves the signature file to the Trash.
    func delete(_ signature: Saved) {
        do {
            try Output.trash(signature.url)
            reload()
        } catch {
            self.error = "Could not delete the signature: \(error.localizedDescription)"
        }
    }
}
