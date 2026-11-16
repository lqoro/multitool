import Testing
import Foundation
import PDFKit
@testable import ConvertDocTools

@Test func registryHasNineToolsInOrder() async {
    let ids = await MainActor.run { ConvertDocTools.all.map(\.id) }
    #expect(ids == ["docs.pdftoword", "docs.imagestopdf", "docs.pdftoimages", "docs.convertdocs", "docs.wordtopdf",
                    "docs.ppttopdf", "docs.exceltopdf", "docs.webtopdf", "docs.markdowntopdf"])
}

// MARK: Markdown

@Test func markdownBlocksAndInline() {
    let md = """
    # Title

    Hello **bold** and *it* with `code <x>` and [link](https://a.com).

    - one
    - two
      - nested
    1. first

    > quote

    | A | B |
    |---|--:|
    | 1 | 2 |

    ```swift
    let x = 1 < 2
    ```
    ---
    """
    let html = MarkdownHTML.blocks(md, baseURL: nil)
    #expect(html.contains("<h1>Title</h1>"))
    #expect(html.contains("<strong>bold</strong>"))
    #expect(html.contains("<em>it</em>"))
    #expect(html.contains("<code>code &lt;x&gt;</code>"))
    #expect(html.contains("<a href=\"https://a.com\">link</a>"))
    #expect(html.contains("<li>nested</li>"))
    #expect(html.contains("<blockquote>"))
    #expect(html.contains("<th style=\"text-align:right\">B</th>"))
    #expect(html.contains("let x = 1 &lt; 2"))
    #expect(html.contains("<hr>"))
}

@Test func markdownResolvesRelativeImages() {
    let html = MarkdownHTML.inline("![pic](img/a.png)", baseURL: nil)
    #expect(html.contains("src=\"img/a.png\""))
    let base = URL(fileURLWithPath: "/tmp/docs/")
    let resolved = MarkdownHTML.inline("![pic](img/a.png) ![w](https://x.com/b.png)", baseURL: base)
    #expect(resolved.contains("file:///tmp/docs/img/a.png"))
    #expect(resolved.contains("https://x.com/b.png"))
}

@Test func markdownEscapesHTMLAndKeepsSnakeCase() {
    #expect(MarkdownHTML.inline("a <b> & snake_case_name", baseURL: nil) == "a &lt;b&gt; &amp; snake_case_name")
}

// MARK: CSV and sources

@Test func csvParsesQuotesAndNewlines() {
    let rows = CSVTable.parse("a,b\n\"x, y\",\"he said \"\"hi\"\"\"\n\"multi\nline\",3\n")
    #expect(rows == [["a", "b"], ["x, y", "he said \"hi\""], ["multi\nline", "3"]])
    #expect(CSVTable.guessDelimiter("a;b;c\n1;2;3") == ";")
}

@Test func webSourceParsing() {
    let result = WebSource.parse(addresses: "example.com/a/b.html\n  https://swift.org \nnot a url\n\nftp://x.com")
    #expect(result.sources.count == 2)
    #expect(result.sources[0].url.absoluteString == "https://example.com/a/b.html")
    #expect(result.sources[0].baseName == "example.com - b")
    #expect(result.invalid == ["not a url", "ftp://x.com"])
}

@Test func weblocIsRead() throws {
    let folder = try Fixture.folder()
    let url = folder.appendingPathComponent("x.webloc")
    try PropertyListSerialization.data(fromPropertyList: ["URL": "https://example.com/p"], format: .xml, options: 0).write(to: url)
    #expect(try WebSource.from(file: url) == .remote(URL(string: "https://example.com/p")!))
}

// MARK: Engines

@Test func appleScriptIsEscapedAndBuilt() {
    #expect(OfficeEngine.quoted("/a/\"b\"\\c") == "\"/a/\\\"b\\\"\\\\c\"")
    let script = OfficeEngine.exportScript(app: .keynote, input: "/in.pptx", output: "/out.pdf", includeNotes: true).joined(separator: "\n")
    #expect(script.contains("tell application \"Keynote\""))
    #expect(script.contains("export style:SlideWithNotes"))
    let pages = OfficeEngine.exportScript(app: .pages, input: "/in.docx", output: "/out.pdf").joined(separator: "\n")
    #expect(pages.contains("as PDF") && !pages.contains("export style"))
}

@Test func sofficeArguments() {
    let args = OfficeEngine.sofficeArguments(input: "/i.pptx", outputFolder: "/o", profile: "/p", includeNotes: true)
    #expect(args.contains("--headless") && args.last == "/i.pptx")
    #expect(args.contains { $0.contains("ExportNotesPages") })
}

// MARK: Pagination

@Test func paginatorLayout() {
    let plan = PDFPaginator.layout(tall: CGSize(width: 1000, height: 5000), paper: CGSize(width: 612, height: 792), margin: 36)
    #expect(abs(plan.scale - 0.54) < 0.001)
    #expect(plan.sliceHeight == 720)
    #expect(plan.pages == 4)
}
