import AppKit
import ImageIO
import KitCore

enum ImagePageSize: String, CaseIterable, Identifiable {
    case fit = "Fit the image"
    case letter = "Letter"
    case a4 = "A4"
    var id: String { rawValue }
    var paper: PaperSize? {
        switch self {
        case .fit: nil
        case .letter: .letter
        case .a4: .a4
        }
    }
}

enum PageOrientation: String, CaseIterable, Identifiable {
    case auto = "Match image"
    case portrait = "Portrait"
    case landscape = "Landscape"
    var id: String { rawValue }
}

struct ImagesPDFOptions {
    var pageSize: ImagePageSize = .fit
    var orientation: PageOrientation = .auto
    /// Margin in points on every side.
    var margin: CGFloat = 0
    /// Fill the page (cropping the overflow) instead of fitting the whole image inside.
    var fill = false
}

enum ImagesToPDF {
    /// Longest page edge when pages follow their images, so huge photos do not make huge pages.
    static let maxFitEdge: CGFloat = 1440

    /// Page size in points for an image of `pixels` size at `dpi`.
    static func pageSize(forImage pixels: CGSize, dpi: CGFloat, options: ImagesPDFOptions) -> CGSize {
        guard let paper = options.pageSize.paper else {
            var size = CGSize(width: pixels.width * 72 / dpi, height: pixels.height * 72 / dpi)
            let longest = max(size.width, size.height)
            if longest > maxFitEdge { size = CGSize(width: size.width * maxFitEdge / longest, height: size.height * maxFitEdge / longest) }
            return CGSize(width: size.width + options.margin * 2, height: size.height + options.margin * 2)
        }
        let landscape: Bool
        switch options.orientation {
        case .auto: landscape = pixels.width > pixels.height
        case .portrait: landscape = false
        case .landscape: landscape = true
        }
        return landscape ? CGSize(width: paper.size.height, height: paper.size.width) : paper.size
    }

    /// Where the image is drawn on a page of `page` size.
    static func imageRect(pixels: CGSize, page: CGSize, options: ImagesPDFOptions) -> CGRect {
        let area = CGRect(origin: .zero, size: page).insetBy(dx: options.margin, dy: options.margin)
        guard area.width > 0, area.height > 0, pixels.width > 0, pixels.height > 0 else { return CGRect(origin: .zero, size: page) }
        let widthScale = area.width / pixels.width, heightScale = area.height / pixels.height
        let scale = options.fill ? max(widthScale, heightScale) : min(widthScale, heightScale)
        let size = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    static func loadImage(_ url: URL) throws -> (image: CGImage, dpi: CGFloat) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw ToolError("\(url.lastPathComponent) is not an image Mac can read.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("Could not decode \(url.lastPathComponent).")
        }
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        return (image, dpi >= 36 ? CGFloat(dpi) : 72)
    }

    static func makePDF(from images: [URL], options: ImagesPDFOptions, to output: URL, progress: (Double) -> Void) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(output as CFURL, mediaBox: &mediaBox, nil) else {
            throw ToolError("Could not create the PDF file.")
        }
        for (index, url) in images.enumerated() {
            try Task.checkCancellation()
            let loaded = try loadImage(url)
            let pixels = CGSize(width: loaded.image.width, height: loaded.image.height)
            let page = pageSize(forImage: pixels, dpi: loaded.dpi, options: options)
            var box = CGRect(origin: .zero, size: page)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            context.beginPDFPage(info)
            context.saveGState()
            context.clip(to: box)
            context.draw(loaded.image, in: imageRect(pixels: pixels, page: page, options: options))
            context.restoreGState()
            context.endPDFPage()
            progress(Double(index + 1) / Double(images.count))
        }
        context.closePDF()
    }
}
