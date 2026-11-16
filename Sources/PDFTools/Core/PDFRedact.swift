import PDFKit
import KitCore

/// A box to black out. `rect` is in display space (normalized, top-left origin).
struct Redaction: Identifiable, Equatable {
    let id = UUID()
    let pageIndex: Int
    var rect: CGRect
    /// The matched text for Find & Redact results; nil for hand-drawn boxes.
    var match: String?
}

enum PDFRedact {
    static let dpi: CGFloat = 200

    /// A box over every occurrence of `term` (case-insensitive) on every page.
    static func find(_ term: String, in document: PDFDocument) -> [Redaction] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [Redaction] = []
        for selection in document.findString(trimmed, withOptions: [.caseInsensitive]) {
            for line in selection.selectionsByLine() {
                for page in line.pages {
                    let index = document.index(for: page)
                    let bounds = line.bounds(for: page).insetBy(dx: -1.5, dy: -1.5)
                    guard index != NSNotFound, bounds.width > 0, bounds.height > 0 else { continue }
                    result.append(Redaction(pageIndex: index, rect: PageGeometry.normalized(bounds, on: page).clampedToUnit, match: trimmed))
                }
            }
        }
        return result
    }

    /// Pages with redactions are replaced by flat images with the boxes painted in, so nothing under
    /// a box survives. Other pages are copied. Document metadata is not carried over.
    static func apply(_ redactions: [Redaction], to document: PDFDocument, keepSearchable: Bool, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        guard !redactions.isEmpty else { throw ToolError("Mark something to redact first.") }
        let byPage = Dictionary(grouping: redactions, by: \.pageIndex)
        let result = PDFDocument()
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index) else { return }
                if let boxes = byPage[index] {
                    result.insert(try flattened(page, boxes: boxes.map(\.rect), keepSearchable: keepSearchable), at: result.pageCount)
                } else {
                    result.insert(try PDFOps.copy(page), at: result.pageCount)
                }
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        return result
    }

    private static func flattened(_ page: PDFPage, boxes: [CGRect], keepSearchable: Bool) throws -> PDFPage {
        let bitmap = try PDFRender.bitmap(of: page, dpi: dpi)
        let pixels = CGSize(width: bitmap.width, height: bitmap.height)
        bitmap.setFillColor(gray: 0, alpha: 1)
        for box in boxes {
            bitmap.fill(PageGeometry.drawingRect(box, in: pixels).integral)
        }
        guard let image = bitmap.makeImage() else { throw ToolError("Could not render a page.") }
        let lines = keepSearchable ? try PDFOCR.recognize(image) : []
        return try PDFRender.imagePage(image, size: PageGeometry.displaySize(of: page), jpegQuality: 0.8, text: lines)
    }
}
