import PDFKit
import KitCore

enum CropScope: String, CaseIterable, Identifiable {
    case allPages, shownPage, trimEach
    var id: String { rawValue }
    var title: String {
        switch self {
        case .allPages: "All pages"
        case .shownPage: "Only the page shown"
        case .trimEach: "Trim each page's margins"
        }
    }
}

/// Preset crop sizes in points.
enum CropSize: String, CaseIterable, Identifiable {
    case free, label4x6, label6x4, label4x4, a6, a5
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: "Free"
        case .label4x6: "4 × 6 in label"
        case .label6x4: "6 × 4 in label"
        case .label4x4: "4 × 4 in label"
        case .a6: "A6"
        case .a5: "A5"
        }
    }
    var points: CGSize? {
        switch self {
        case .free: nil
        case .label4x6: CGSize(width: 288, height: 432)
        case .label6x4: CGSize(width: 432, height: 288)
        case .label4x4: CGSize(width: 288, height: 288)
        case .a6: CGSize(width: 297.6, height: 419.5)
        case .a5: CGSize(width: 419.5, height: 595.3)
        }
    }
}

enum PDFCrop {
    /// Sets the page's size (media box and every other box) to `rect`, given in display space.
    static func crop(_ page: PDFPage, to rect: CGRect) throws {
        let target = PageGeometry.pageRect(rect.clampedToUnit, on: page)
        guard target.width >= 1, target.height >= 1 else { throw ToolError("The crop area is empty.") }
        for box in [PDFDisplayBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox] {
            page.setBounds(target, for: box)
        }
    }

    /// A copy cropped to the same display-space rect on every page, or only on `onlyPage`.
    static func cropped(_ document: PDFDocument, to rect: CGRect, onlyPage: Int? = nil) throws -> PDFDocument {
        if let onlyPage, onlyPage >= document.pageCount {
            throw ToolError("This PDF has no page \(onlyPage + 1).")
        }
        let result = try PDFOps.pages(Array(0..<document.pageCount), of: document)
        for index in 0..<result.pageCount where onlyPage == nil || onlyPage == index {
            if let page = result.page(at: index) { try crop(page, to: rect) }
        }
        return result
    }

    /// A copy with every page cropped to its own content. Blank pages are left alone.
    static func trimmed(_ document: PDFDocument, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        let result = try PDFOps.pages(Array(0..<document.pageCount), of: document)
        for index in 0..<result.pageCount {
            try Task.checkCancellation()
            if let page = result.page(at: index), let content = try contentBounds(of: page) {
                try crop(page, to: content)
            }
            progress(Double(index + 1) / Double(result.pageCount))
        }
        return result
    }

    /// The display-space rect around everything that is not white, with a small margin. Nil for a blank page.
    static func contentBounds(of page: PDFPage, margin: CGFloat = 4) throws -> CGRect? {
        let bitmap = try PDFRender.bitmap(of: page, dpi: 100, maxSide: 2000, gray: true)
        guard let data = bitmap.data else { return nil }
        let width = bitmap.width, height = bitmap.height, rowBytes = bitmap.bytesPerRow
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let threshold: UInt8 = 245
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            let row = pixels + y * rowBytes
            var first = -1, last = -1
            for x in 0..<width where row[x] < threshold {
                if first < 0 { first = x }
                last = x
            }
            guard first >= 0 else { continue }
            minX = min(minX, first); maxX = max(maxX, last)
            minY = min(minY, y); maxY = y
        }
        guard maxX >= 0 else { return nil }
        let size = PageGeometry.displaySize(of: page)
        let marginX = margin / size.width, marginY = margin / size.height
        // Bitmap row 0 is the top of the page, matching display space.
        return CGRect(
            x: CGFloat(minX) / CGFloat(width) - marginX,
            y: CGFloat(minY) / CGFloat(height) - marginY,
            width: CGFloat(maxX - minX + 1) / CGFloat(width) + 2 * marginX,
            height: CGFloat(maxY - minY + 1) / CGFloat(height) + 2 * marginY
        ).clampedToUnit
    }

    /// A display-space rect of `points` size centred on `center`, kept inside the page.
    static func rect(of points: CGSize, centeredOn center: CGPoint, pageSize: CGSize) -> CGRect {
        let width = min(points.width / pageSize.width, 1), height = min(points.height / pageSize.height, 1)
        let x = min(max(center.x - width / 2, 0), 1 - width)
        let y = min(max(center.y - height / 2, 0), 1 - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
