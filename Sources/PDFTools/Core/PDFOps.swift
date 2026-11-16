import PDFKit
import UniformTypeIdentifiers
import KitCore

enum SplitMode: Equatable {
    case everyPage
    case every(Int)
    case ranges(String)
}

/// One page of an Organize result: which source page, and extra clockwise rotation in degrees.
struct PageEdit: Identifiable, Equatable {
    let id = UUID()
    let sourceIndex: Int
    var rotation = 0
}

/// Page-level PDF operations. Nothing here touches the file a document came from.
enum PDFOps {
    // MARK: Reading and writing

    static func open(_ url: URL, password: String? = nil) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw ToolError("\(url.lastPathComponent) is not a PDF that can be read.")
        }
        if document.isLocked {
            guard let password, !password.isEmpty else {
                throw ToolError("\(url.lastPathComponent) is password protected. Unlock it with Remove Password first.")
            }
            guard document.unlock(withPassword: password) else {
                throw ToolError("That password does not open \(url.lastPathComponent).")
            }
        }
        guard document.pageCount > 0 else { throw ToolError("\(url.lastPathComponent) has no pages.") }
        return document
    }

    static func write(_ document: PDFDocument, to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard document.pageCount > 0 else { throw ToolError("There are no pages to save.") }
        guard document.write(to: url, withOptions: options) else {
            throw ToolError("Could not save \(url.lastPathComponent).")
        }
    }

    static func copy(_ page: PDFPage) throws -> PDFPage {
        guard let copy = page.copy() as? PDFPage else { throw ToolError("Could not copy a page.") }
        return copy
    }

    /// A new document holding copies of the given pages, in the given order.
    static func pages(_ indexes: [Int], of document: PDFDocument) throws -> PDFDocument {
        let result = PDFDocument()
        for index in indexes {
            guard let page = document.page(at: index) else { throw ToolError("There is no page \(index + 1).") }
            result.insert(try copy(page), at: result.pageCount)
        }
        result.documentAttributes = document.documentAttributes
        return result
    }

    // MARK: Merge

    /// Joins PDFs and images in order. Each image becomes one page at its own size.
    static func merge(_ urls: [URL], bookmarks: Bool, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        let result = PDFDocument()
        let outline = PDFOutline()
        for (position, url) in urls.enumerated() {
            try Task.checkCancellation()
            let firstIndex = result.pageCount
            if Files.accepts(url, types: [.pdf]) {
                let source = try open(url)
                for index in 0..<source.pageCount {
                    if let page = source.page(at: index) { result.insert(try copy(page), at: result.pageCount) }
                }
            } else {
                result.insert(try imagePage(url), at: result.pageCount)
            }
            if bookmarks, let firstPage = result.page(at: firstIndex) {
                let entry = PDFOutline()
                entry.label = url.deletingPathExtension().lastPathComponent
                let top = firstPage.bounds(for: .cropBox).maxY
                entry.destination = PDFDestination(page: firstPage, at: CGPoint(x: 0, y: top))
                outline.insertChild(entry, at: outline.numberOfChildren)
            }
            progress(Double(position + 1) / Double(urls.count))
        }
        if bookmarks { result.outlineRoot = outline }
        return result
    }

    /// One page showing the image at its original size (pixels at the file's own resolution).
    static func imagePage(_ url: URL) throws -> PDFPage {
        let (image, dpi) = try PDFRender.loadImage(url)
        let size = CGSize(width: CGFloat(image.width) * 72 / dpi, height: CGFloat(image.height) * 72 / dpi)
        let keepsLossless = image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst
        return try PDFRender.imagePage(image, size: size, jpegQuality: keepsLossless ? nil : 0.9)
    }

    // MARK: Split, extract, delete, organize

    /// The page groups a split produces, each becoming one file.
    static func splitGroups(_ mode: SplitMode, pageCount: Int) throws -> [[Int]] {
        switch mode {
        case .everyPage:
            return (0..<pageCount).map { [$0] }
        case .every(let size):
            guard size >= 1 else { throw ToolError("Pages per file must be at least 1.") }
            return stride(from: 0, to: pageCount, by: size).map { Array($0..<min($0 + size, pageCount)) }
        case .ranges(let text):
            return try PageRanges.parse(text, pageCount: pageCount)
        }
    }

    static func split(_ document: PDFDocument, mode: SplitMode) throws -> [(label: String, document: PDFDocument)] {
        try splitGroups(mode, pageCount: document.pageCount).map {
            (PageRanges.label(for: $0), try pages($0, of: document))
        }
    }

    static func deleting(_ removed: Set<Int>, from document: PDFDocument) throws -> PDFDocument {
        let kept = (0..<document.pageCount).filter { !removed.contains($0) }
        guard !kept.isEmpty else { throw ToolError("That would remove every page. Keep at least one.") }
        return try pages(kept, of: document)
    }

    static func organized(_ document: PDFDocument, edits: [PageEdit]) throws -> PDFDocument {
        guard !edits.isEmpty else { throw ToolError("There are no pages left to export.") }
        let result = try pages(edits.map(\.sourceIndex), of: document)
        for (index, edit) in edits.enumerated() {
            guard let page = result.page(at: index) else { continue }
            page.rotation = (((page.rotation + edit.rotation) % 360) + 360) % 360
        }
        return result
    }

    // MARK: Passwords

    static func protectOptions(password: String, allowPrinting: Bool, allowCopying: Bool) -> [PDFDocumentWriteOption: Any] {
        var permissions: UInt = PDFAccessPermissions.allowsContentAccessibility.rawValue
            | PDFAccessPermissions.allowsFormFieldEntry.rawValue
        if allowPrinting {
            permissions |= PDFAccessPermissions.allowsLowQualityPrinting.rawValue | PDFAccessPermissions.allowsHighQualityPrinting.rawValue
        }
        if allowCopying { permissions |= PDFAccessPermissions.allowsContentCopying.rawValue }
        return [
            .userPasswordOption: password,
            // With the same owner and user password, opening the file grants full rights, so any restriction
            // would be meaningless. Use a separate random owner password whenever something is restricted.
            .ownerPasswordOption: (allowPrinting && allowCopying) ? password : UUID().uuidString + UUID().uuidString,
            .accessPermissionsOption: NSNumber(value: permissions),
        ]
    }

    /// Saves a copy that needs `password` to open.
    static func protect(_ document: PDFDocument, to url: URL, password: String, allowPrinting: Bool, allowCopying: Bool) throws {
        guard !password.isEmpty else { throw ToolError("Type a password first.") }
        try write(document, to: url, options: protectOptions(password: password, allowPrinting: allowPrinting, allowCopying: allowCopying))
    }

    /// An unprotected copy of a PDF the user has the password for. Never guesses.
    static func unlocked(_ url: URL, password: String) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw ToolError("\(url.lastPathComponent) is not a PDF that can be read.")
        }
        guard document.isEncrypted else { throw ToolError("\(url.lastPathComponent) has no password.") }
        guard document.unlock(withPassword: password) else {
            throw ToolError("That password does not open \(url.lastPathComponent).")
        }
        guard document.permissionsStatus == .owner || (document.allowsCopying && document.allowsPrinting) else {
            throw ToolError("\(url.lastPathComponent) restricts printing or copying. Enter its owner password to lift that.")
        }
        // Writing an unlocked document keeps its encryption, so the pages go into a fresh one.
        return try pages(Array(0..<document.pageCount), of: document)
    }
}
