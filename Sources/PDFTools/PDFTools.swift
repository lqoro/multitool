import SwiftUI
import KitCore

/// Registry for this module. Add one `Tool` per tool; keep each tool's view in its own file.
public enum PDFTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "docs.scan", name: "Scan Document", summary: "Scan paper with your iPhone or from photos into a straightened, cleaned-up PDF.",
                 category: .docs, symbol: "doc.viewfinder", keywords: ["scanner", "continuity camera", "iphone", "receipt", "photo", "ocr"]) { ScanTool() },
            Tool(id: "docs.redact", name: "Redact PDF", summary: "Black out text or areas so they are truly removed, not just covered.",
                 category: .docs, symbol: "eye.slash", keywords: ["black out", "censor", "hide", "privacy", "remove text"]) { RedactTool() },
            Tool(id: "docs.fillforms", name: "Fill & Flatten Forms", summary: "Fill in PDF forms, type where there are no fields, and lock the answers in.",
                 category: .docs, symbol: "list.bullet.rectangle", keywords: ["form", "fill", "flatten", "fields", "checkbox", "type on pdf"]) { FillFormsTool() },
            Tool(id: "docs.searchable", name: "Make PDF Searchable", summary: "Add an invisible text layer to scans so you can search and copy them.",
                 category: .docs, symbol: "text.viewfinder", keywords: ["ocr", "recognize", "text layer", "scan", "searchable"]) { SearchableTool() },
            Tool(id: "docs.sign", name: "Sign PDF", summary: "Draw, type or import your signature and place it on a document.",
                 category: .docs, symbol: "signature", keywords: ["signature", "sign", "contract", "initials"]) { SignTool() },
            Tool(id: "docs.merge", name: "Merge PDFs", summary: "Join PDFs and images into one document, in the order you choose.",
                 category: .docs, symbol: "doc.on.doc", keywords: ["combine", "join", "append", "bookmarks"]) { MergeTool() },
            Tool(id: "docs.split", name: "Split PDF", summary: "Cut a PDF into single pages, every few pages or typed ranges.",
                 category: .docs, symbol: "scissors", keywords: ["separate", "ranges", "break apart", "pages"]) { SplitTool() },
            Tool(id: "docs.organize", name: "Organize PDF", summary: "Reorder, rotate and remove pages in a thumbnail grid.",
                 category: .docs, symbol: "square.grid.3x3", keywords: ["reorder", "rotate", "rearrange", "pages", "sort"]) { OrganizeTool() },
            Tool(id: "docs.deletepages", name: "Delete Pages", summary: "Remove the pages you don't need and save the rest.",
                 category: .docs, symbol: "trash", keywords: ["remove pages", "blank pages", "drop"]) { DeletePagesTool() },
            Tool(id: "docs.extractpages", name: "Extract Pages", summary: "Save chosen pages as a new PDF, together or one file each.",
                 category: .docs, symbol: "doc.badge.plus", keywords: ["pull out", "save pages", "select pages"]) { ExtractPagesTool() },
            Tool(id: "docs.crop", name: "Crop PDF", summary: "Cut pages down to a smaller size, like a 4 × 6 shipping label.",
                 category: .docs, symbol: "crop", keywords: ["label", "trim", "margins", "4x6", "shipping", "page size"]) { CropTool() },
            Tool(id: "docs.compress", name: "Compress PDF", summary: "Shrink PDFs by recompressing the images inside them.",
                 category: .docs, symbol: "arrow.down.right.and.arrow.up.left", keywords: ["reduce size", "smaller", "shrink", "email"]) { CompressTool() },
            Tool(id: "docs.addpassword", name: "Add Password", summary: "Lock PDFs with a password and limit printing or copying.",
                 category: .docs, symbol: "lock", keywords: ["encrypt", "protect", "secure", "permissions"]) { AddPasswordTool() },
            Tool(id: "docs.removepassword", name: "Remove Password", summary: "Save an unlocked copy of a PDF you have the password for.",
                 category: .docs, symbol: "lock.open", keywords: ["unlock", "decrypt", "remove protection"]) { RemovePasswordTool() },
        ]
    }
}
