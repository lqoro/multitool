import PDFKit
import Vision
import CoreText
import KitCore

/// One recognized line. `box` is normalized with a bottom-left origin (Vision's convention).
struct TextLine: Equatable {
    let text: String
    let box: CGRect
}

enum ExistingTextPolicy: String, CaseIterable, Identifiable {
    case leave, recognizeAgain
    var id: String { rawValue }
    var title: String { self == .leave ? "Leave them" : "Recognise again" }
}

enum PDFOCR {
    static let dpi: CGFloat = 300

    /// On-device text recognition. The language is detected automatically.
    static func recognize(_ image: CGImage) throws -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            throw ToolError("Text recognition failed: \(error.localizedDescription)")
        }
        return (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { TextLine(text: $0.string, box: observation.boundingBox) }
        }
    }

    static func hasText(_ page: PDFPage) -> Bool {
        !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Draws `lines` as invisible (searchable, selectable) text, each stretched to cover its box.
    static func drawInvisible(_ lines: [TextLine], in context: CGContext, size: CGSize) {
        guard !lines.isEmpty else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        for line in lines {
            let box = CGRect(x: line.box.minX * size.width, y: line.box.minY * size.height,
                             width: line.box.width * size.width, height: line.box.height * size.height)
            guard box.width > 0, box.height > 0 else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, max(box.height * 0.8, 1), nil)
            let attributed = NSAttributedString(string: line.text, attributes: [.font: font])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            guard width > 0 else { continue }
            context.saveGState()
            context.translateBy(x: box.minX, y: box.minY + box.height * 0.2)
            context.scaleBy(x: box.width / width, y: 1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    /// Adds an invisible text layer to pages without text. Pages that already have text are copied
    /// unchanged (`.leave`) or redrawn as 300 dpi images and recognized afresh (`.recognizeAgain`).
    static func makeSearchable(_ document: PDFDocument, existing: ExistingTextPolicy, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        let result = PDFDocument()
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let pageHasText = hasText(page)
                let newPage: PDFPage
                if pageHasText && existing == .leave {
                    newPage = try PDFOps.copy(page)
                } else {
                    let image = try PDFRender.image(of: page, dpi: dpi)
                    let lines = try recognize(image)
                    if pageHasText {
                        newPage = try PDFRender.imagePage(image, size: PageGeometry.displaySize(of: page), jpegQuality: 0.8, text: lines)
                    } else {
                        newPage = try PDFRender.overlay(page) { context, size in drawInvisible(lines, in: context, size: size) }
                    }
                }
                result.insert(newPage, at: result.pageCount)
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        result.documentAttributes = document.documentAttributes
        return result
    }
}
