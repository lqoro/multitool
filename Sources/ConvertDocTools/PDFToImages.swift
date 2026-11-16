import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import KitCore

enum PageImageFormat: String, CaseIterable, Identifiable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC"
    var id: String { rawValue }
    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }
    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }
}

enum PDFToImages {
    /// "name-3.png", zero-padded to the width needed for `total` pages so names sort correctly.
    static func fileName(base: String, page: Int, total: Int, ext: String) -> String {
        let width = String(total).count
        return "\(base)-\(String(format: "%0\(width)d", page)).\(ext)"
    }

    static func encode(_ image: CGImage, as format: PageImageFormat, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac cannot write \(format.rawValue) images.")
        }
        let properties: [CFString: Any] = format == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not write \(url.lastPathComponent).") }
    }

    /// Exports every page. A PDF with several pages gets its own folder inside `folder`.
    static func export(_ pdf: URL, format: PageImageFormat, dpi: Double, into folder: URL, progress: (Double) -> Void) throws -> [URL] {
        guard let document = PDFDocument(url: pdf) else { throw ToolError("\(pdf.lastPathComponent) is not a readable PDF.") }
        if document.isLocked { throw ToolError("\(pdf.lastPathComponent) is password protected.") }
        let total = document.pageCount
        guard total > 0 else { throw ToolError("\(pdf.lastPathComponent) has no pages.") }
        let base = pdf.deletingPathExtension().lastPathComponent
        var target = folder
        if total > 1 {
            target = Output.uniqueURL(in: folder, name: base, ext: "")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        }
        var written: [URL] = []
        for index in 0..<total {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let image = try PDFPageRender.image(of: page, dpi: dpi)
                let name = total == 1 ? base : fileName(base: base, page: index + 1, total: total, ext: format.fileExtension)
                let url = total == 1
                    ? Output.uniqueURL(in: target, name: name, ext: format.fileExtension)
                    : target.appendingPathComponent(name)
                try encode(image, as: format, to: url)
                written.append(url)
            }
            progress(Double(index + 1) / Double(total))
        }
        return total > 1 ? [target] : written
    }
}
