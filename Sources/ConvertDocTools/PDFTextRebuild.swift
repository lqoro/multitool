import AppKit
import PDFKit
import Vision
import KitCore

/// One line of text found on a PDF page, with the size it was set in.
struct PDFLine: Equatable {
    var text: String
    var size: CGFloat
    var isBold: Bool
}

enum PDFTextRebuild {
    // MARK: Reading a page

    /// Lines of embedded text. Empty for scanned pages.
    static func embeddedLines(of page: PDFPage) -> [PDFLine] {
        guard let attributed = page.attributedString, attributed.length > 0 else { return [] }
        let whole = attributed.string as NSString
        var lines: [PDFLine] = []
        var location = 0
        while location < whole.length {
            let range = whole.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            let text = whole.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            var size: CGFloat = 0
            var bold = 0, total = 0
            attributed.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? NSFont else { return }
                size = max(size, font.pointSize)
                total += run.length
                if font.fontDescriptor.symbolicTraits.contains(.bold) { bold += run.length }
            }
            lines.append(PDFLine(text: text, size: size > 0 ? size : 12, isBold: total > 0 && bold * 2 > total))
        }
        return lines
    }

    /// Text recognised from the page image, top to bottom. Throws if recognition fails.
    static func ocrLines(of page: PDFPage) throws -> [PDFLine] {
        let image = try PDFPageRender.image(of: page, dpi: 300)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let points = CGFloat(image.height) * 72 / 300
        return (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
                return PDFLine(text: text, size: observation.boundingBox.height * points * 0.85, isBold: false)
            }
    }

    // MARK: Structure

    enum Block: Equatable {
        case heading(String, level: Int)
        case paragraph(String)
        case listItem(String)
        case pageBreak
    }

    static func bodySize(of lines: [PDFLine]) -> CGFloat {
        var weights: [CGFloat: Int] = [:]
        for line in lines { weights[line.size.rounded(), default: 0] += line.text.count }
        return weights.max { $0.value < $1.value }?.key ?? 11
    }

    static func listText(_ line: String) -> String? {
        guard let range = line.range(of: #"^(?:[•·▪◦‣\-–—*]|\d{1,3}[.)]|[a-z][.)])\s+"#, options: .regularExpression) else { return nil }
        return String(line[range.upperBound...])
    }

    /// Groups lines into headings, paragraphs and list items.
    static func blocks(from lines: [PDFLine], bodySize body: CGFloat) -> [Block] {
        var blocks: [Block] = []
        var paragraph = ""
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph)); paragraph = "" }
        }
        var inList = false
        for line in lines {
            let ratio = line.size / max(body, 1)
            if ratio >= 1.18 || (line.isBold && ratio >= 1.05 && line.text.count < 80 && !line.text.hasSuffix(".")) {
                flush(); inList = false
                let level = ratio >= 1.7 ? 1 : (ratio >= 1.35 ? 2 : 3)
                if case .heading(let previous, let l)? = blocks.last, l == level {
                    blocks[blocks.count - 1] = .heading(previous + " " + line.text, level: level)
                } else {
                    blocks.append(.heading(line.text, level: level))
                }
            } else if let item = listText(line.text) {
                flush(); inList = true
                blocks.append(.listItem(item))
            } else if inList, case .listItem(let previous)? = blocks.last, !endsSentence(previous) {
                blocks[blocks.count - 1] = .listItem(join(previous, line.text))
            } else {
                inList = false
                if paragraph.isEmpty { paragraph = line.text }
                else if endsSentence(paragraph) && line.text.first?.isUppercase == true && paragraph.count < 60 { flush(); paragraph = line.text }
                else { paragraph = join(paragraph, line.text) }
            }
        }
        flush()
        return blocks
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.last else { return true }
        return ".!?:;".contains(last)
    }

    /// Joins two wrapped lines, repairing a hyphenated word break.
    static func join(_ first: String, _ second: String) -> String {
        if first.hasSuffix("-"), let before = first.dropLast().last, before.isLetter, second.first?.isLowercase == true {
            return String(first.dropLast()) + second
        }
        return first + " " + second
    }

    // MARK: Output

    static func attributedString(from blocks: [Block], bodySize: CGFloat = 11) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let body = NSFont(name: "Helvetica", size: bodySize) ?? NSFont.systemFont(ofSize: bodySize)
        func append(_ text: String, font: NSFont, style: NSParagraphStyle) {
            result.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .paragraphStyle: style]))
        }
        for block in blocks {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 8
            switch block {
            case .heading(let text, let level):
                style.paragraphSpacingBefore = 10
                append(text, font: NSFont(name: "Helvetica-Bold", size: [22, 17, 14][level - 1]) ?? .boldSystemFont(ofSize: [22, 17, 14][level - 1]), style: style)
            case .paragraph(let text):
                append(text, font: body, style: style)
            case .listItem(let text):
                style.firstLineHeadIndent = 18
                style.headIndent = 34
                style.paragraphSpacing = 3
                style.tabStops = [NSTextTab(textAlignment: .left, location: 34)]
                append("•\t" + text, font: body, style: style)
            case .pageBreak:
                result.append(NSAttributedString(string: "\u{000C}"))
            }
        }
        return result
    }

    enum Output: String, CaseIterable, Identifiable {
        case docx, rtf, txt
        var id: String { rawValue }
        var title: String {
            switch self {
            case .docx: "Word (.docx)"
            case .rtf: "Rich Text (.rtf)"
            case .txt: "Plain Text (.txt)"
            }
        }
    }

    static func data(for text: NSAttributedString, as output: Output) throws -> Data {
        let range = NSRange(location: 0, length: text.length)
        switch output {
        case .docx: return try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        case .rtf: return try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        case .txt: return Data(text.string.replacingOccurrences(of: "\u{000C}", with: "\n\n").utf8)
        }
    }

    /// Converts a whole PDF. Returns the document text as attributed string and the number of OCR'd pages.
    static func convert(_ document: PDFDocument, pageBreaks: Bool, ocr: Bool, progress: (Double) -> Void) throws -> (text: NSAttributedString, ocrPages: Int) {
        var perPage: [[PDFLine]] = []
        var ocrPages = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            var lines = embeddedLines(of: page)
            if lines.map(\.text.count).reduce(0, +) < 10 && ocr {
                lines = try ocrLines(of: page)
                ocrPages += 1
            }
            perPage.append(lines)
            progress(Double(index + 1) / Double(document.pageCount))
        }
        let body = bodySize(of: perPage.flatMap { $0 })
        var blocks: [Block] = []
        for (index, lines) in perPage.enumerated() {
            if pageBreaks && index > 0 { blocks.append(.pageBreak) }
            blocks += Self.blocks(from: lines, bodySize: body)
        }
        return (attributedString(from: blocks), ocrPages)
    }
}
