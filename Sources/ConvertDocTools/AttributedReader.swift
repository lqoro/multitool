import AppKit
import KitCore

/// Reads document files into attributed strings with AppKit's importers.
enum AttributedReader {
    @MainActor static func read(_ url: URL) async throws -> NSAttributedString {
        guard let format = DocFormat.from(extension: url.pathExtension) else {
            throw ToolError("\(url.lastPathComponent) is not a supported document type.")
        }
        let type = documentType(for: url, format: format)
        // The HTML importer is built on WebKit and must run on the main thread.
        return try load(url, type)
    }

    private static func load(_ url: URL, _ type: NSAttributedString.DocumentType) throws -> NSAttributedString {
        do {
            return try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
        } catch {
            throw ToolError("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private static func documentType(for url: URL, format: DocFormat) -> NSAttributedString.DocumentType {
        switch format {
        case .docx: .officeOpenXML
        case .doc: .docFormat
        case .odt: .openDocument
        case .rtf: url.pathExtension.lowercased() == "rtfd" ? .rtfd : .rtf
        case .html: .html
        case .txt, .md: .plain
        }
    }
}
