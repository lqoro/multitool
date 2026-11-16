import AppKit
import PDFKit
import KitCore

/// Rasterising PDF pages.
enum PDFPageRender {
    /// Longest pixel edge we allow, so huge pages at 300 dpi cannot exhaust memory.
    static let maxPixelEdge: CGFloat = 12_000

    static func image(of page: PDFPage, dpi: Double) throws -> CGImage {
        try autoreleasepool { try render(page, dpi: dpi) }
    }

    private static func render(_ page: PDFPage, dpi: Double) throws -> CGImage {
        let box = page.bounds(for: .cropBox)
        let swapped = page.rotation % 180 != 0
        let points = swapped ? CGSize(width: box.height, height: box.width) : box.size
        var scale = CGFloat(dpi) / 72
        scale = min(scale, maxPixelEdge / max(points.width, points.height, 1))
        let size = NSSize(width: max((points.width * scale).rounded(), 1), height: max((points.height * scale).rounded(), 1))
        let thumbnail = page.thumbnail(of: size, for: .cropBox)
        var rect = CGRect(origin: .zero, size: thumbnail.size)
        guard let cg = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw ToolError("Could not draw a page of the PDF.")
        }
        return cg
    }
}
