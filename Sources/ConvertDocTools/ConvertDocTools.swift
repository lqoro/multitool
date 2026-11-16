import SwiftUI
import KitCore

public enum ConvertDocTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "docs.pdftoword", name: "PDF to Word", summary: "Turn PDFs into editable Word documents, reading scanned pages too",
                 category: .docs, symbol: "doc.richtext", keywords: ["docx", "ocr", "rtf", "convert", "pdf"]) { PDFToWordView() },
            Tool(id: "docs.imagestopdf", name: "Images to PDF", summary: "Combine photos and scans into one PDF, in the order you choose",
                 category: .docs, symbol: "photo.on.rectangle", keywords: ["jpg", "png", "heic", "combine", "pdf"]) { ImagesToPDFView() },
            Tool(id: "docs.pdftoimages", name: "PDF to Images", summary: "Save every PDF page as a PNG, JPEG or HEIC image",
                 category: .docs, symbol: "photo.stack", keywords: ["jpg", "png", "export pages", "dpi"]) { PDFToImagesView() },
            Tool(id: "docs.convertdocs", name: "Convert Documents", summary: "Switch between Word, OpenDocument, RTF, HTML, text and Markdown",
                 category: .docs, symbol: "arrow.triangle.2.circlepath.doc.on.clipboard", keywords: ["docx", "odt", "rtf", "markdown", "md", "html", "txt"]) { ConvertDocsView() },
            Tool(id: "docs.wordtopdf", name: "Word to PDF", summary: "Turn Word, RTF, OpenDocument, text and HTML files into PDFs",
                 category: .docs, symbol: "doc.text", keywords: ["docx", "doc", "rtf", "pages", "libreoffice"]) { WordToPDFView() },
            Tool(id: "docs.ppttopdf", name: "PowerPoint to PDF", summary: "Turn slide decks into PDFs with Keynote or LibreOffice",
                 category: .docs, symbol: "rectangle.on.rectangle", keywords: ["pptx", "ppt", "keynote", "slides", "presentation"]) { PowerPointToPDFView() },
            Tool(id: "docs.exceltopdf", name: "Excel to PDF", summary: "Turn spreadsheets into PDFs with Numbers or LibreOffice",
                 category: .docs, symbol: "tablecells", keywords: ["xlsx", "xls", "csv", "numbers", "spreadsheet"]) { ExcelToPDFView() },
            Tool(id: "docs.webtopdf", name: "Web Page to PDF", summary: "Save web pages as PDFs, on pages or as one long page",
                 category: .docs, symbol: "safari", keywords: ["url", "website", "html", "webarchive", "print"]) { WebToPDFView() },
            Tool(id: "docs.markdowntopdf", name: "Markdown to PDF", summary: "Typeset Markdown notes and READMEs as clean PDFs",
                 category: .docs, symbol: "text.document", keywords: ["md", "readme", "github", "notes"]) { MarkdownToPDFView() },
        ]
    }
}
