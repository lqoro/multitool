import Foundation
import KitCore
import PDFKit
import UniformTypeIdentifiers
import Vision

/// On-device text recognition for images and PDF pages.
enum OCR {
    /// One recognised line. `box` is in Vision's unit space: origin bottom-left, y up.
    struct Line: Equatable {
        var text: String
        var box: CGRect
    }

    static let fileTypes: [UTType] = [.image, .pdf]
    static let pdfRenderScale: CGFloat = 2.5
    static let paragraphGapFactor: CGFloat = 0.8

    /// Reading-order text: lines sorted top to bottom, pieces on the same row joined left to right,
    /// and a blank line wherever the vertical gap is large enough to be a paragraph break.
    static func layout(_ lines: [Line]) -> String {
        var rows: [[Line]] = []
        for line in lines.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let anchor = rows.last?.first, abs(anchor.box.midY - line.box.midY) < min(anchor.box.height, line.box.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        var output = ""
        var previousBottom: CGFloat?
        for row in rows {
            let top = row.map(\.box.maxY).max() ?? 0, bottom = row.map(\.box.minY).min() ?? 0
            if let previousBottom {
                output += previousBottom - top > (top - bottom) * paragraphGapFactor ? "\n\n" : "\n"
            }
            output += row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            previousBottom = bottom
        }
        return output
    }

    private static func recognize(_ handler: VNImageRequestHandler, accurate: Bool) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = accurate
        request.automaticallyDetectsLanguage = true
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { Line(text: $0.string, box: observation.boundingBox) }
        }
        return layout(lines)
    }

    static func recognize(_ image: CGImage, accurate: Bool = true) throws -> String {
        try recognize(VNImageRequestHandler(cgImage: image), accurate: accurate)
    }

    static func recognize(imageAt url: URL, accurate: Bool = true) throws -> String {
        try recognize(VNImageRequestHandler(url: url), accurate: accurate)
    }

    static func recognize(_ page: PDFPage, accurate: Bool = true) throws -> String {
        let bounds = page.bounds(for: .mediaBox)
        let size = CGSize(width: bounds.width * pdfRenderScale, height: bounds.height * pdfRenderScale)
        guard size.width >= 1, size.height >= 1, let image = page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ToolError("Could not render page \(page.label ?? "") for text recognition.")
        }
        return try recognize(image, accurate: accurate)
    }

    static func openPDF(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw ToolError("\(url.lastPathComponent) could not be opened as a PDF.") }
        guard !document.isLocked else { throw ToolError("\(url.lastPathComponent) is password-protected. Remove the password first.") }
        return document
    }

    static func hasText(_ page: PDFPage) -> Bool {
        !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Text of each page of a PDF. Pages that already carry text keep it; the rest are recognised.
    static func pages(ofPDF url: URL, accurate: Bool = true, progress: @Sendable (Double) -> Void = { _ in }) throws -> [String] {
        let document = try openPDF(url)
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            pages.append(hasText(page) ? (page.string ?? "") : try recognize(page, accurate: accurate))
            progress(Double(index + 1) / Double(document.pageCount))
        }
        return pages
    }

    /// All the text in an image or PDF file. Runs off the main thread.
    static func text(of url: URL, accurate: Bool = true, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            if url.pathExtension.lowercased() == "pdf" {
                return try pages(ofPDF: url, accurate: accurate, progress: progress)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .joined(separator: "\n\n")
            }
            let text = try recognize(imageAt: url, accurate: accurate)
            progress(1)
            return text
        }.value
    }
}
