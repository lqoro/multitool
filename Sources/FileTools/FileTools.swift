import SwiftUI
import KitCore

public enum FileTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(
                id: "files.qrcode", name: "QR Code",
                summary: "Make QR codes for links, text and Wi-Fi, or read codes and barcodes from images.",
                category: .files, symbol: "qrcode",
                keywords: ["barcode", "wifi", "scan", "link", "svg"]
            ) { QRCodeTool() },
            Tool(
                id: "files.rename", name: "Batch Rename",
                summary: "Rename many files at once with find and replace, numbering, dates or case changes.",
                category: .files, symbol: "pencil.line",
                keywords: ["rename", "regex", "number", "files", "undo"]
            ) { RenameTool() },
            Tool(
                id: "files.duplicates", name: "Find Duplicates",
                summary: "Find identical files across folders and move the extras to the Trash.",
                category: .files, symbol: "square.on.square",
                keywords: ["duplicate", "same", "clean", "space", "hash"]
            ) { DuplicatesTool() },
            Tool(
                id: "files.zip", name: "Zip & Unzip",
                summary: "Open ZIP, RAR, 7z and TAR files, or make a ZIP, with a password if you like.",
                category: .files, symbol: "doc.zipper",
                keywords: ["archive", "rar", "7z", "tar", "extract", "compress", "password"]
            ) { ZipTool() },
            Tool(
                id: "files.organizedownloads", name: "Organize Downloads",
                summary: "Sort downloaded images by the site they came from, into folders or Photos albums.",
                category: .files, symbol: "square.and.arrow.down.on.square",
                keywords: ["downloads", "images", "source", "photos", "where from", "sort"]
            ) { OrganizeDownloadsTool() },
        ]
    }
}
