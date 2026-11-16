import AppKit
import KitCore
import PDFKit
import UniformTypeIdentifiers

/// A document read into text. PDFs keep one string per page; other files are a single "page".
struct LoadedDocument {
    var url: URL
    var pages: [String]
    var isPaged: Bool
    /// Formatted contents, for formats that can be written back (RTF, HTML, Word, OpenDocument).
    var attributed: NSAttributedString?
    /// Indexes of PDF pages that have no text layer (scans).
    var pagesWithoutText: [Int] = []

    var text: String { pages.joined(separator: "\n\n") }
}

enum DocumentLoader {
    static let richExtensions: Set<String> = ["rtf", "rtfd", "html", "htm", "doc", "docx", "odt", "webarchive"]
    static let subtitleExtensions: Set<String> = ["srt", "vtt"]
    static let subtitleTypes: [UTType] = subtitleExtensions.sorted().compactMap { UTType(filenameExtension: $0) }

    /// Everything `load` understands.
    static let types: [UTType] = [.text, .pdf, .rtfd, .webArchive]
        + ["doc", "docx", "odt", "md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        + subtitleTypes

    static func documentType(forExtension ext: String) -> NSAttributedString.DocumentType? {
        switch ext.lowercased() {
        case "rtf": .rtf
        case "rtfd": .rtfd
        case "html", "htm": .html
        case "doc": .docFormat
        case "docx": .officeOpenXML
        case "odt": .openDocument
        case "webarchive": .webArchive
        default: nil
        }
    }

    /// Reads a document. HTML import needs the main thread, so the whole call is main-actor.
    @MainActor
    static func load(_ url: URL) throws -> LoadedDocument {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            let document = try OCR.openPDF(url)
            let pages = (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
            let empty = pages.indices.filter { pages[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return LoadedDocument(url: url, pages: pages.map(unwrapLines), isPaged: true, pagesWithoutText: empty)
        }
        if richExtensions.contains(ext) {
            do {
                let attributed = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
                return LoadedDocument(url: url, pages: [attributed.string], isPaged: false, attributed: attributed)
            } catch {
                throw ToolError("\(url.lastPathComponent) could not be read: \(error.localizedDescription)")
            }
        }
        guard let data = try? Data(contentsOf: url) else { throw ToolError("\(url.lastPathComponent) could not be read.") }
        guard let text = decodeText(data) else { throw ToolError("\(url.lastPathComponent) is not a text file this tool can read.") }
        return LoadedDocument(url: url, pages: [subtitleExtensions.contains(ext) ? SRT.spokenText(text) : text], isPaged: false)
    }

    /// Text from raw bytes: UTF-8 first, then UTF-16 when it has a byte-order mark, then Windows-1252.
    static func decodeText(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16) { return text }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Joins the hard line breaks a PDF puts at the edge of the page, so sentences read in one piece.
    /// A break is kept after a blank line, and after a short line that ends a sentence.
    static func unwrapLines(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let longest = lines.map(\.count).max() ?? 0
        var output = ""
        for (index, line) in lines.enumerated() {
            guard !line.isEmpty else {
                if !output.hasSuffix("\n\n") && !output.isEmpty { output += output.hasSuffix("\n") ? "\n" : "\n\n" }
                continue
            }
            let isLast = index == lines.count - 1
            let nextIsEmpty = isLast || lines[index + 1].isEmpty
            let endsSentence = line.last.map { ".!?:”\"".contains($0) } ?? false
            let isShort = Double(line.count) < Double(longest) * 0.75
            if nextIsEmpty || (endsSentence && isShort) {
                output += line + (isLast ? "" : "\n")
            } else if line.hasSuffix("-"), line.dropLast().last?.isLetter == true, lines[index + 1].first?.isLowercase == true {
                output += line.dropLast()
            } else {
                output += line + " "
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum TextFiles {
    /// Writes `text` as a new .txt (or other) file in a fresh run folder and returns its URL.
    static func save(_ text: String, toolName: String, name: String, ext: String = "txt") throws -> URL {
        let url = Output.uniqueURL(in: try Output.runFolder(for: toolName), name: name, ext: ext)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if AppSettings.shared.revealWhenDone { Output.reveal([url]) }
        return url
    }
}
