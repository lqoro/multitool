import PDFKit

/// Converts between page space (PDF points, bottom-left origin, before rotation) and display space:
/// rects normalized to 0...1 with a top-left origin over the page as it appears on screen
/// (crop box, with the page's rotation applied). Every on-screen overlay uses display space.
enum PageGeometry {
    static func quarterTurns(_ page: PDFPage) -> Int {
        (((page.rotation % 360) + 360) % 360) / 90
    }

    /// Size in points of the page as displayed.
    static func displaySize(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return quarterTurns(page) % 2 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    static func normalized(_ rect: CGRect, on page: PDFPage) -> CGRect {
        normalized(rect, box: page.bounds(for: .cropBox), quarterTurns: quarterTurns(page))
    }

    static func pageRect(_ normalized: CGRect, on page: PDFPage) -> CGRect {
        pageRect(normalized, box: page.bounds(for: .cropBox), quarterTurns: quarterTurns(page))
    }

    static func normalized(_ rect: CGRect, box: CGRect, quarterTurns: Int) -> CGRect {
        let x, y, w, h, fullW, fullH: CGFloat
        switch quarterTurns {
        case 1: (x, y, w, h, fullW, fullH) = (rect.minY - box.minY, box.maxX - rect.maxX, rect.height, rect.width, box.height, box.width)
        case 2: (x, y, w, h, fullW, fullH) = (box.maxX - rect.maxX, box.maxY - rect.maxY, rect.width, rect.height, box.width, box.height)
        case 3: (x, y, w, h, fullW, fullH) = (box.maxY - rect.maxY, rect.minX - box.minX, rect.height, rect.width, box.height, box.width)
        default: (x, y, w, h, fullW, fullH) = (rect.minX - box.minX, rect.minY - box.minY, rect.width, rect.height, box.width, box.height)
        }
        guard fullW > 0, fullH > 0 else { return .zero }
        return CGRect(x: x / fullW, y: 1 - (y + h) / fullH, width: w / fullW, height: h / fullH)
    }

    static func pageRect(_ normalized: CGRect, box: CGRect, quarterTurns: Int) -> CGRect {
        let sideways = quarterTurns % 2 == 1
        let fullW = sideways ? box.height : box.width
        let fullH = sideways ? box.width : box.height
        let x = normalized.minX * fullW, y = (1 - normalized.maxY) * fullH
        let w = normalized.width * fullW, h = normalized.height * fullH
        switch quarterTurns {
        case 1: return CGRect(x: box.maxX - y - h, y: box.minY + x, width: h, height: w)
        case 2: return CGRect(x: box.maxX - x - w, y: box.maxY - y - h, width: w, height: h)
        case 3: return CGRect(x: box.minX + y, y: box.maxY - x - w, width: h, height: w)
        default: return CGRect(x: box.minX + x, y: box.minY + y, width: w, height: h)
        }
    }

    /// A display-space rect (normalized, top-left origin) in a bottom-left-origin drawing area of `size`.
    static func drawingRect(_ normalized: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: normalized.minX * size.width, y: (1 - normalized.maxY) * size.height,
               width: normalized.width * size.width, height: normalized.height * size.height)
    }
}

extension CGRect {
    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Keeps a normalized rect inside 0...1.
    var clampedToUnit: CGRect { standardized.intersection(.unit) }
}
