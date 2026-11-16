import PDFKit
import Quartz
import KitCore

enum CompressQuality: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var note: String {
        switch self {
        case .low: "Smallest file. Fine for reading on screen and email."
        case .medium: "Good for screens and everyday printing."
        case .high: "Larger, for printing and zooming in."
        }
    }
    /// Target image resolution.
    var dpi: Int {
        switch self {
        case .low: 96
        case .medium: 150
        case .high: 220
        }
    }
    var jpegQuality: Double {
        switch self {
        case .low: 0.3
        case .medium: 0.5
        case .high: 0.7
        }
    }
}

enum PDFCompress {
    /// Settings for a Quartz filter that downsamples and re-encodes the images inside a PDF.
    static func filterSettings(_ quality: CompressQuality) -> [String: Any] {
        [
            "Domains": ["Applications": true, "Printing": true],
            "FilterType": 1,
            "Name": "Multitool \(quality.title)",
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "Compression Quality": quality.jpegQuality,
                "ImageCompression": "ImageJPEGCompress",
                "ImageScaleSettings": [
                    "ImageResolution": quality.dpi,
                    "ImageScaleInterpolate": true,
                    "ImageSizeMax": quality.dpi * 17,
                    "ImageSizeMin": 0,
                ],
            ]]],
        ]
    }

    /// Writes a smaller copy of `document` to `url`.
    /// `keepText` recompresses the images in place, so text stays text. Without it every page becomes
    /// one JPEG, which is smaller still for scans but leaves nothing to select.
    static func compress(_ document: PDFDocument, to url: URL, quality: CompressQuality, keepText: Bool, progress: (Double) -> Void = { _ in }) throws {
        if keepText {
            let filterURL = FileManager.default.temporaryDirectory.appendingPathComponent("multitool-\(UUID().uuidString).qfilter")
            defer { try? FileManager.default.removeItem(at: filterURL) }
            try PropertyListSerialization.data(fromPropertyList: filterSettings(quality), format: .xml, options: 0).write(to: filterURL)
            guard let filter = QuartzFilter(url: filterURL) else {
                throw ToolError("Could not set up image recompression. Turn off Keep text selectable and try again.")
            }
            try PDFOps.write(document, to: url, options: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
            progress(1)
        } else {
            let result = PDFDocument()
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = document.page(at: index) else { return }
                    let image = try PDFRender.image(of: page, dpi: CGFloat(quality.dpi))
                    result.insert(try PDFRender.imagePage(image, size: PageGeometry.displaySize(of: page), jpegQuality: quality.jpegQuality), at: result.pageCount)
                }
                progress(Double(index + 1) / Double(document.pageCount))
            }
            result.documentAttributes = document.documentAttributes
            try PDFOps.write(result, to: url)
        }
    }

    /// Compresses `input` to `output`. When the result is not smaller, `output` is a plain copy of the
    /// original instead. Returns whether the file got smaller.
    @discardableResult
    static func compressFile(_ input: URL, to output: URL, quality: CompressQuality, keepText: Bool, progress: (Double) -> Void = { _ in }) throws -> Bool {
        let document = try PDFOps.open(input)
        try compress(document, to: output, quality: quality, keepText: keepText, progress: progress)
        if fileSize(output) < fileSize(input) { return true }
        try FileManager.default.removeItem(at: output)
        try FileManager.default.copyItem(at: input, to: output)
        return false
    }
}

/// Size on disk, read fresh. `Files.size` goes through URL resource values, which are cached per URL
/// and go stale once a file is rewritten.
func fileSize(_ url: URL) -> Int64 {
    ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
}
