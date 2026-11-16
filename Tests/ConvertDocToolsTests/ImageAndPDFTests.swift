import Testing
import Foundation
import PDFKit
import KitCore
@testable import ConvertDocTools

@Test func fitPageFollowsImageAndCapsSize() {
    var options = ImagesPDFOptions()
    #expect(ImagesToPDF.pageSize(forImage: CGSize(width: 144, height: 72), dpi: 72, options: options) == CGSize(width: 144, height: 72))
    let big = ImagesToPDF.pageSize(forImage: CGSize(width: 8000, height: 4000), dpi: 72, options: options)
    #expect(big.width == 1440 && big.height == 720)
    options.margin = 10
    #expect(ImagesToPDF.pageSize(forImage: CGSize(width: 144, height: 72), dpi: 72, options: options) == CGSize(width: 164, height: 92))
}

@Test func paperPageOrientation() {
    var options = ImagesPDFOptions(pageSize: .a4)
    #expect(ImagesToPDF.pageSize(forImage: CGSize(width: 200, height: 100), dpi: 72, options: options) == CGSize(width: 842, height: 595))
    options.orientation = .portrait
    #expect(ImagesToPDF.pageSize(forImage: CGSize(width: 200, height: 100), dpi: 72, options: options) == CGSize(width: 595, height: 842))
}

@Test func imageRectFitsAndFills() {
    var options = ImagesPDFOptions(pageSize: .letter, margin: 36)
    let fit = ImagesToPDF.imageRect(pixels: CGSize(width: 1000, height: 500), page: CGSize(width: 612, height: 792), options: options)
    #expect(abs(fit.width - 540) < 0.01 && abs(fit.height - 270) < 0.01 && abs(fit.midX - 306) < 0.01)
    options.fill = true
    let fill = ImagesToPDF.imageRect(pixels: CGSize(width: 1000, height: 500), page: CGSize(width: 612, height: 792), options: options)
    #expect(abs(fill.height - 720) < 0.01)
}

@Test func imagesBecomeOrderedPDFAndBackToImages() throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = try Fixture.png("a.png", in: folder, width: 200, height: 100)
    let b = try Fixture.png("b.png", in: folder, width: 100, height: 300)
    let pdf = folder.appendingPathComponent("out.pdf")
    try ImagesToPDF.makePDF(from: [b, a], options: ImagesPDFOptions(), to: pdf) { _ in }
    let document = try #require(PDFDocument(url: pdf))
    #expect(document.pageCount == 2)
    #expect(document.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 100, height: 300))
    #expect(document.page(at: 1)!.bounds(for: .mediaBox).size == CGSize(width: 200, height: 100))

    let out = folder.appendingPathComponent("images", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let result = try PDFToImages.export(pdf, format: .jpeg, dpi: 144, into: out) { _ in }
    let isDirectory = try result[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory
    #expect(result.count == 1 && isDirectory == true)
    let pages = try FileManager.default.contentsOfDirectory(atPath: result[0].path).sorted()
    #expect(pages == ["out-1.jpg", "out-2.jpg"])
    let image = NSImage(contentsOf: result[0].appendingPathComponent("out-1.jpg"))!
    #expect(image.representations[0].pixelsWide == 200 && image.representations[0].pixelsHigh == 600)
}

@Test func singlePagePDFExportsLooseFile() throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = try Fixture.png("a.png", in: folder, width: 100, height: 100)
    let pdf = folder.appendingPathComponent("one.pdf")
    try ImagesToPDF.makePDF(from: [a], options: ImagesPDFOptions(), to: pdf) { _ in }
    let out = folder.appendingPathComponent("o", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let files = try PDFToImages.export(pdf, format: .png, dpi: 72, into: out) { _ in }
    #expect(files.map(\.lastPathComponent) == ["one.png"])
    let heic = try PDFToImages.export(pdf, format: .heic, dpi: 72, into: out) { _ in }
    #expect(heic[0].pathExtension == "heic")
}

@Test func pageFileNamesArePadded() {
    #expect(PDFToImages.fileName(base: "x", page: 3, total: 12, ext: "png") == "x-03.png")
}

@Test func badImageIsReported() throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let bad = folder.appendingPathComponent("bad.png")
    try Data("nope".utf8).write(to: bad)
    #expect(throws: ToolError.self) {
        try ImagesToPDF.makePDF(from: [bad], options: ImagesPDFOptions(), to: folder.appendingPathComponent("o.pdf")) { _ in }
    }
}

// MARK: PDF text rebuild

@Test func linesBecomeHeadingsParagraphsAndLists() {
    let lines = [
        PDFLine(text: "Big Title", size: 24, isBold: true),
        PDFLine(text: "This is a paragraph that wraps over", size: 11, isBold: false),
        PDFLine(text: "two lines with a hyphen-", size: 11, isBold: false),
        PDFLine(text: "ated word.", size: 11, isBold: false),
        PDFLine(text: "• first item", size: 11, isBold: false),
        PDFLine(text: "2. second item", size: 11, isBold: false),
    ]
    let blocks = PDFTextRebuild.blocks(from: lines, bodySize: 11)
    #expect(blocks == [
        .heading("Big Title", level: 1),
        .paragraph("This is a paragraph that wraps over two lines with a hyphenated word."),
        .listItem("first item"), .listItem("second item"),
    ])
}

@MainActor @Test func builtInPDFPaginatesAndPDFToWordReadsItBack() throws {
    let body = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 400)
    let text = NSMutableAttributedString(string: "Annual Report\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 26)])
    text.append(NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 11)]))
    let data = try BuiltInPDF.render(text, paper: PaperSize.letter.size)
    let document = try #require(PDFDocument(data: data))
    #expect(document.pageCount > 1)

    let converted = try PDFTextRebuild.convert(document, pageBreaks: true, ocr: false) { _ in }
    #expect(converted.text.string.hasPrefix("Annual Report"))
    #expect(converted.text.string.contains("quick brown fox"))
    #expect(converted.text.string.contains("\u{000C}"))
    #expect(converted.ocrPages == 0)
    let docx = try PDFTextRebuild.data(for: converted.text, as: .docx)
    #expect(docx.prefix(2) == Data([0x50, 0x4B]))
    let plain = String(decoding: try PDFTextRebuild.data(for: converted.text, as: .txt), as: UTF8.self)
    #expect(!plain.contains("\u{000C}"))
}

@Test func scannedPageIsReadWithOCR() throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let image = try Fixture.png("scan.png", in: folder, width: 1600, height: 500, text: "Invoice Total 4242", fontSize: 110)
    let pdf = folder.appendingPathComponent("scan.pdf")
    try ImagesToPDF.makePDF(from: [image], options: ImagesPDFOptions(), to: pdf) { _ in }
    let document = try #require(PDFDocument(url: pdf))
    let converted = try PDFTextRebuild.convert(document, pageBreaks: false, ocr: true) { _ in }
    #expect(converted.ocrPages == 1)
    #expect(converted.text.string.contains("4242"))
    let skipped = try PDFTextRebuild.convert(document, pageBreaks: false, ocr: false) { _ in }
    #expect(skipped.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
}
