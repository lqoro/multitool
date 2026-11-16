import PDFKit
import ImageIO
import UniformTypeIdentifiers
import KitCore

/// Turning pages into bitmaps and drawings back into pages.
enum PDFRender {
    /// The page as displayed (crop box, rotation and annotations applied) on a white background.
    static func bitmap(of page: PDFPage, dpi: CGFloat, maxSide: CGFloat = 5000, gray: Bool = false) throws -> CGContext {
        let size = PageGeometry.displaySize(of: page)
        var scale = dpi / 72
        let longest = max(size.width, size.height) * scale
        if longest > maxSide { scale *= maxSide / longest }
        let width = max(Int((size.width * scale).rounded()), 1)
        let height = max(Int((size.height * scale).rounded()), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw ToolError("Could not render a page (\(width) × \(height) pixels).") }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.saveGState()
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        draw(page, in: context)
        context.restoreGState()
        return context
    }

    static func image(of page: PDFPage, dpi: CGFloat, maxSide: CGFloat = 5000, gray: Bool = false) throws -> CGImage {
        guard let image = try bitmap(of: page, dpi: dpi, maxSide: maxSide, gray: gray).makeImage() else {
            throw ToolError("Could not render a page.")
        }
        return image
    }

    /// Draws the page as displayed with its bottom-left corner at the origin, one unit per point.
    static func draw(_ page: PDFPage, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.saveGState()
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A new one-page PDF of `size` points drawn by `draw`.
    static func singlePage(size: CGSize, draw: (CGContext) -> Void) throws -> PDFPage {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw ToolError("Could not create a PDF page.")
        }
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        guard let page = PDFDocument(data: data as Data)?.page(at: 0) else { throw ToolError("Could not create a PDF page.") }
        return page
    }

    /// A copy of `page` (kept as vectors, annotations baked in, rotation applied) with `draw` on top.
    /// `draw` works in points with a bottom-left origin over the page as displayed.
    static func overlay(_ page: PDFPage, draw: (CGContext, CGSize) -> Void) throws -> PDFPage {
        let size = PageGeometry.displaySize(of: page)
        return try singlePage(size: size) { context in
            self.draw(page, in: context)
            draw(context, size)
        }
    }

    /// A page that is just `image`, with optional invisible text over it.
    static func imagePage(_ image: CGImage, size: CGSize, jpegQuality: CGFloat?, text: [TextLine] = []) throws -> PDFPage {
        let stored = try jpegQuality.map { try jpegBacked(image, quality: $0) } ?? image
        return try singlePage(size: size) { context in
            context.draw(stored, in: CGRect(origin: .zero, size: size))
            PDFOCR.drawInvisible(text, in: context, size: size)
        }
    }

    static func jpegData(_ image: CGImage, quality: CGFloat) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ToolError("Could not encode an image.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not encode an image.") }
        return data as Data
    }

    /// Re-encodes as JPEG. A PDF context stores a JPEG-backed image as that JPEG, not as raw pixels.
    static func jpegBacked(_ image: CGImage, quality: CGFloat) throws -> CGImage {
        let data = try jpegData(image, quality: quality)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ToolError("Could not encode an image.") }
        return decoded
    }

    /// Loads an image file upright (EXIF orientation applied), scaled down so its longer side is at most `maxSide`.
    static func loadImage(_ url: URL, maxSide: Int = 8000) throws -> (image: CGImage, dpi: CGFloat) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ToolError("\(url.lastPathComponent) is not an image that can be read.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("\(url.lastPathComponent) is not an image that can be read.")
        }
        var dpi = (properties[kCGImagePropertyDPIWidth] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
        // A downscaled image must keep its physical size, so its resolution drops by the same ratio.
        let originalSide = max((properties[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0, (properties[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0)
        let newSide = CGFloat(max(image.width, image.height))
        if originalSide > newSide, newSide > 0 { dpi *= newSide / originalSide }
        return (image, dpi)
    }
}

/// Runs blocking work off the main thread. Cancelling the caller cancels the work at its next
/// `Task.checkCancellation()`.
@discardableResult
func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
    let task = Task.detached(priority: .userInitiated) { try work() }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}
