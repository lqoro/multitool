import PDFKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import KitCore

enum ScanLook: String, CaseIterable, Identifiable {
    case color, grayscale, blackAndWhite
    var id: String { rawValue }
    var title: String {
        switch self {
        case .color: "Color"
        case .grayscale: "Grayscale"
        case .blackAndWhite: "Black & White"
        }
    }
}

enum ScanPageSize: String, CaseIterable, Identifiable {
    case fit, a4, letter
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fit: "Match the page"
        case .a4: "A4"
        case .letter: "US Letter"
        }
    }
    /// Nil means the page takes the scan's own proportions.
    var points: CGSize? {
        switch self {
        case .fit: nil
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .letter: CGSize(width: 612, height: 792)
        }
    }
}

/// One scanned page: the straightened image plus extra clockwise quarter turns.
struct ScanPage: Identifiable {
    let id = UUID()
    let image: CGImage
    var quarterTurns = 0
}

enum PDFScan {
    private static let context = CIContext()
    /// Long side of a "Match the page" page, in points (the long side of A4).
    static let fitLongSide: CGFloat = 842

    /// The paper's corners in the photo, or nil when no page edges are found.
    static func detectDocument(in image: CGImage) -> VNRectangleObservation? {
        let handler = VNImageRequestHandler(cgImage: image)
        let segmentation = VNDetectDocumentSegmentationRequest()
        // A failed detection is treated like "no edges found": the whole photo is used.
        if (try? handler.perform([segmentation])) != nil,
           let found = segmentation.results?.first, found.confidence >= 0.5, area(of: found) > 0.1 {
            return found
        }
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumConfidence = 0.6
        rectangles.minimumSize = 0.3
        rectangles.maximumObservations = 1
        rectangles.quadratureTolerance = 30
        rectangles.minimumAspectRatio = 0.2
        if (try? handler.perform([rectangles])) != nil, let found = rectangles.results?.first {
            return found
        }
        return nil
    }

    private static func area(of observation: VNRectangleObservation) -> CGFloat {
        observation.boundingBox.width * observation.boundingBox.height
    }

    /// The page cropped out of the photo and squared up. Returns the photo unchanged when no page is found.
    static func straightened(_ image: CGImage) throws -> CGImage {
        guard let found = detectDocument(in: image) else { return image }
        let size = CGSize(width: image.width, height: image.height)
        func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage: image)
        filter.topLeft = pixel(found.topLeft)
        filter.topRight = pixel(found.topRight)
        filter.bottomLeft = pixel(found.bottomLeft)
        filter.bottomRight = pixel(found.bottomRight)
        guard let output = filter.outputImage, output.extent.width >= 32, output.extent.height >= 32,
              let result = context.createCGImage(output, from: output.extent) else { return image }
        return result
    }

    static func rotated(_ image: CGImage, quarterTurns: Int) throws -> CGImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return image }
        let orientation: CGImagePropertyOrientation = [.up, .right, .down, .left][turns]
        let ci = CIImage(cgImage: image).oriented(orientation)
        guard let result = context.createCGImage(ci, from: ci.extent) else { throw ToolError("Could not rotate a page.") }
        return result
    }

    /// Cleans the page up for the chosen look. Grayscale and black & white come back as one-channel images.
    static func applyLook(_ image: CGImage, look: ScanLook) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let controls = CIFilter.colorControls()
        controls.inputImage = input
        controls.contrast = look == .color ? 1.1 : 1.2
        controls.saturation = look == .color ? 1.05 : 0
        controls.brightness = look == .color ? 0 : 0.03
        guard var output = controls.outputImage else { throw ToolError("Could not clean up a page.") }
        if look == .blackAndWhite {
            let threshold = CIFilter.colorThresholdOtsu()
            threshold.inputImage = output
            guard let thresholded = threshold.outputImage else { throw ToolError("Could not clean up a page.") }
            output = thresholded
        }
        let gray = look != .color
        let made = context.createCGImage(
            output, from: input.extent,
            format: gray ? .L8 : .RGBA8,
            colorSpace: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        )
        guard let made else { throw ToolError("Could not clean up a page.") }
        return made
    }

    /// Page size in points for an image of `pixels`, and where the image sits on it.
    static func layout(pixels: CGSize, pageSize: ScanPageSize) -> (page: CGSize, image: CGRect) {
        guard pixels.width > 0, pixels.height > 0 else { return (.zero, .zero) }
        let scale = fitLongSide / max(pixels.width, pixels.height)
        let natural = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        guard var page = pageSize.points else { return (natural, CGRect(origin: .zero, size: natural)) }
        // Turn the paper to match the scan.
        if (natural.width > natural.height) != (page.width > page.height) { page = CGSize(width: page.height, height: page.width) }
        let fitted = CanvasMath.fitted(natural, in: page)
        let origin = CGPoint(x: (page.width - fitted.width) / 2, y: (page.height - fitted.height) / 2)
        return (page, CGRect(origin: origin, size: fitted))
    }

    static func makePage(_ scan: ScanPage, look: ScanLook, pageSize: ScanPageSize, searchable: Bool) throws -> PDFPage {
        let upright = try rotated(scan.image, quarterTurns: scan.quarterTurns)
        let cleaned = try applyLook(upright, look: look)
        // Black & white stays lossless: flat two-tone images compress far better that way.
        let stored = look == .blackAndWhite ? cleaned : try PDFRender.jpegBacked(cleaned, quality: 0.75)
        let lines = searchable ? try PDFOCR.recognize(cleaned) : []
        let placed = layout(pixels: CGSize(width: cleaned.width, height: cleaned.height), pageSize: pageSize)
        return try PDFRender.singlePage(size: placed.page) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(origin: .zero, size: placed.page))
            context.draw(stored, in: placed.image)
            context.translateBy(x: placed.image.minX, y: placed.image.minY)
            PDFOCR.drawInvisible(lines, in: context, size: placed.image.size)
        }
    }

    static func document(_ pages: [ScanPage], look: ScanLook, pageSize: ScanPageSize, searchable: Bool, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        guard !pages.isEmpty else { throw ToolError("Add a page to scan first.") }
        let result = PDFDocument()
        for (index, scan) in pages.enumerated() {
            try Task.checkCancellation()
            result.insert(try makePage(scan, look: look, pageSize: pageSize, searchable: searchable), at: result.pageCount)
            progress(Double(index + 1) / Double(pages.count))
        }
        return result
    }

    /// Pages of a PDF that is already a scan (Continuity Camera sends these), as images.
    static func pages(fromScannedPDF data: Data) throws -> [ScanPage] {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else {
            throw ToolError("The scan could not be read.")
        }
        return try (0..<document.pageCount).compactMap { document.page(at: $0) }.map {
            ScanPage(image: try PDFRender.image(of: $0, dpi: 200))
        }
    }
}
