import Testing
import Foundation
import PDFKit
import KitCore
@testable import ConvertDocTools

private let sampleHTML = """
<html><body><h1>Quarterly Plan</h1><p>Hello <b>bold</b> and <i>italic</i> with a <a href="https://example.com/x">link</a>.</p>
<ul><li>alpha</li><li>beta</li></ul></body></html>
"""

private func unzipList(_ url: URL) async throws -> String {
    try await Shell.run("/usr/bin/unzip", ["-l", url.path]).stdout
}

@MainActor @Test func htmlConvertsToEveryFormat() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let input = folder.appendingPathComponent("plan.html")
    try sampleHTML.write(to: input, atomically: true, encoding: .utf8)
    for format in DocFormat.allCases {
        let out = folder.appendingPathComponent(format.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = try await DocConversion.convert(input, to: format, in: out)
        #expect(files.count == 1, "\(format.rawValue)")
        #expect(files[0].pathExtension == format.rawValue)
        #expect(Files.size(files[0]) > 0)
    }
}

@MainActor @Test func docxRoundTripsToMarkdown() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let input = folder.appendingPathComponent("plan.html")
    try sampleHTML.write(to: input, atomically: true, encoding: .utf8)
    let docx = try await DocConversion.convert(input, to: .docx, in: folder)[0]
    let md = try await DocConversion.convert(docx, to: .md, in: folder)[0]
    let text = try String(contentsOf: md, encoding: .utf8)
    #expect(text.contains("# Quarterly Plan"))
    #expect(text.contains("**bold**"))
    #expect(text.contains("*italic*"))
        #expect(text.contains("- alpha") && text.contains("- beta"))
}

@MainActor @Test func markdownConvertsToDocxAndRtf() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let input = folder.appendingPathComponent("note.md")
    try "# Heading\n\nSome **strong** text.\n\n- a\n- b\n".write(to: input, atomically: true, encoding: .utf8)
    let docx = try await DocConversion.convert(input, to: .docx, in: folder)[0]
    #expect(try await unzipList(docx).contains("word/document.xml"))
    let rtf = try await DocConversion.convert(input, to: .rtf, in: folder)[0]
    #expect(rtf.pathExtension == "rtf")
    let back = try await AttributedReader.read(rtf)
    #expect(back.string.contains("Heading") && back.string.contains("strong"))
}

@MainActor @Test func picturesSurviveRtfdMarkdownAndHtml() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let png = try Fixture.png("pic.png", in: folder, width: 40, height: 40)
    let html = folder.appendingPathComponent("pic.html")
    try "<html><body><p>Before</p><img src=\"\(png.absoluteString)\"><p>After</p></body></html>".write(to: html, atomically: true, encoding: .utf8)
    // RTF with pictures becomes an RTFD bundle.
    let rtf = try await DocConversion.convert(html, to: .rtf, in: folder)
    #expect(rtf.count == 1 && rtf[0].pathExtension == "rtfd")
    // The bundle converts to Markdown with the picture saved beside it.
    let md = try await DocConversion.convert(rtf[0], to: .md, in: folder)
    #expect(md.count == 2)
    let text = try String(contentsOf: md[0], encoding: .utf8)
    #expect(text.contains("![image 1](pic_images/image-1."))
    #expect(FileManager.default.fileExists(atPath: md[1].appendingPathComponent("image-1.png").path))
    // HTML output keeps the picture next to the page, in its own folder.
    let out = folder.appendingPathComponent("html-out", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let page = try await DocConversion.convert(rtf[0], to: .html, in: out)
    #expect(page.count == 1)
    let contents = try FileManager.default.contentsOfDirectory(atPath: page[0].path)
    #expect(contents.contains("pic.html") && contents.count == 2)
}

@MainActor @Test func unsupportedInputIsRejected() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let input = folder.appendingPathComponent("x.xyz")
    try "x".write(to: input, atomically: true, encoding: .utf8)
    await #expect(throws: ToolError.self) { try await DocConversion.convert(input, to: .docx, in: folder) }
}

@MainActor @Test func docxKeepsPageBreaks() async throws {
    let text = NSAttributedString(string: "Page one\n\u{000C}Page two\n")
    let data = try PDFTextRebuild.data(for: text, as: .docx)
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("p.docx")
    try data.write(to: file)
    let xml = try await Shell.run("/usr/bin/unzip", ["-p", file.path, "word/document.xml"]).stdout
    #expect(xml.contains("w:type=\"page\"") || xml.contains("w:pageBreakBefore") || xml.contains("lastRenderedPageBreak"))
}

// MARK: PDF rendering through WebKit

@MainActor @Test func markdownRendersToPaginatedPDF() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let png = try Fixture.png("local.png", in: folder, width: 300, height: 120)
    var md = "# Release Notes\n\nIntro with **bold** words.\n\n![local](\(png.lastPathComponent))\n\n"
    for index in 1...120 { md += "- line item number \(index)\n" }
    let input = folder.appendingPathComponent("notes.md")
    try md.write(to: input, atomically: true, encoding: .utf8)
    let out = folder.appendingPathComponent("out", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let pdf = try await MarkdownToPDFView.convert(input, in: out, style: .github, paper: .a4)
    let document = try #require(PDFDocument(url: pdf))
    #expect(document.pageCount >= 2)
    #expect(document.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842))
    let text = document.string ?? ""
    #expect(text.contains("Release Notes") && text.contains("line item number 120"))
}

@MainActor @Test func localWebPageRendersLongOrPaginated() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let page = folder.appendingPathComponent("page.html")
    let rows = (1...150).map { "<p>Paragraph \($0) of the saved page</p>" }.joined()
    try "<html><head><title>T</title></head><body><h1>Saved Page</h1>\(rows)</body></html>".write(to: page, atomically: true, encoding: .utf8)
    let long = try await WebToPDFView.save(.local(page), layout: .oneLong, paper: .letter, folder: folder)
    let longDoc = try #require(PDFDocument(url: long))
    #expect(longDoc.pageCount == 1)
    #expect(longDoc.page(at: 0)!.bounds(for: .mediaBox).height > 1000)
    let paged = try await WebToPDFView.save(.local(page), layout: .paginated, paper: .letter, folder: folder)
    let pagedDoc = try #require(PDFDocument(url: paged))
    #expect(pagedDoc.pageCount > 1)
    #expect((pagedDoc.string ?? "").contains("Paragraph 150"))
}

@MainActor @Test func webArchiveRenders() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let html = folder.appendingPathComponent("a.html")
    try "<html><body><h1>Archived Heading</h1></body></html>".write(to: html, atomically: true, encoding: .utf8)
    let archive = folder.appendingPathComponent("a.webarchive")
    try await Shell.runChecked("/usr/bin/textutil", ["-convert", "webarchive", "-output", archive.path, html.path])
    let pdf = try await WebToPDFView.save(.local(archive), layout: .oneLong, paper: .letter, folder: folder)
    #expect((PDFDocument(url: pdf)?.string ?? "").contains("Archived Heading"))
}

@MainActor @Test func unreachableAddressFailsWithMessage() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let missing = WebSource.remote(URL(string: "https://localhost:9/nothing")!)
    await #expect(throws: ToolError.self) { try await WebToPDFView.save(missing, layout: .oneLong, paper: .letter, folder: folder) }
}

@MainActor @Test func csvAndBuiltInWordToPDF() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let csv = folder.appendingPathComponent("sheet.csv")
    try "Name,Amount\nWidget,10\n\"Gadget, large\",25.5\n".write(to: csv, atomically: true, encoding: .utf8)
    let pdf = try await ExcelToPDFView.convertCSV(csv, in: folder)
    let text = PDFDocument(url: pdf)?.string ?? ""
    #expect(text.contains("Gadget, large") && text.contains("25.5"))
    #expect(PDFDocument(url: pdf)!.page(at: 0)!.bounds(for: .mediaBox).width == 792)

    let xlsx = folder.appendingPathComponent("book.xlsx")
    try Data().write(to: xlsx)
    await #expect(throws: ToolError.self) { try await ExcelToPDFView.convertCSV(xlsx, in: folder) }

    let doc = folder.appendingPathComponent("letter.rtf")
    try await Shell.runChecked("/usr/bin/textutil", ["-convert", "rtf", "-output", doc.path, folder.appendingPathComponent("sheet.csv").path])
    let wordPDF = try await WordToPDFView.convertBuiltIn(doc, in: folder, paper: .a4)
    #expect((PDFDocument(url: wordPDF)?.string ?? "").contains("Widget"))
}


@Test func markdownNameAvoidsBothFileAndImagesFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdname-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(DocConversion.uniqueMarkdownName("Report", in: folder) == "Report")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("Report_images"), withIntermediateDirectories: true)
    #expect(DocConversion.uniqueMarkdownName("Report", in: folder) == "Report 2")
    try "x".write(to: folder.appendingPathComponent("Report 2.md"), atomically: true, encoding: .utf8)
    #expect(DocConversion.uniqueMarkdownName("Report", in: folder) == "Report 3")
}
