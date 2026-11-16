import CoreGraphics
import Foundation
import KitCore

/// Cuts one tall PDF page (a rendered web page) into paper-sized pages.
enum PDFPaginator {
    /// Number of pages needed and the content height of each, for a tall page scaled to fit the paper width.
    static func layout(tall: CGSize, paper: CGSize, margin: CGFloat) -> (pages: Int, scale: CGFloat, sliceHeight: CGFloat) {
        let contentWidth = max(paper.width - margin * 2, 1)
        let sliceHeight = max(paper.height - margin * 2, 1)
        let scale = contentWidth / max(tall.width, 1)
        let pages = max(Int((tall.height * scale / sliceHeight).rounded(.up)), 1)
        return (pages, scale, sliceHeight)
    }

    static func paginate(_ tall: Data, paper: CGSize, margin: CGFloat) throws -> Data {
        guard let provider = CGDataProvider(data: tall as CFData), let source = CGPDFDocument(provider), let page = source.page(at: 1) else {
            throw ToolError("The rendered page could not be read back.")
        }
        let box = page.getBoxRect(.mediaBox)
        let plan = layout(tall: box.size, paper: paper, margin: margin)
        let output = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: output), let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ToolError("Could not create the PDF.")
        }
        let contentRect = CGRect(x: margin, y: margin, width: paper.width - margin * 2, height: plan.sliceHeight)
        for index in 0..<plan.pages {
            context.beginPDFPage(nil)
            context.saveGState()
            context.clip(to: contentRect)
            context.translateBy(x: margin, y: paper.height - margin + CGFloat(index) * plan.sliceHeight - box.height * plan.scale)
            context.scaleBy(x: plan.scale, y: plan.scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return output as Data
    }
}
