import Testing
import PDFKit
@testable import PDFTools

@Suite struct ContentTests {
    @Test func ocrAddsInvisibleText() throws {
        let scan = PDFDocument()
        scan.insert(try PDFRender.imagePage(try Fixtures.textImage("HELLO WORLD"), size: CGSize(width: 612, height: 216), jpegQuality: 0.9), at: 0)
        #expect(!PDFOCR.hasText(scan.page(at: 0)!))
        let searchable = try Fixtures.roundTrip(try PDFOCR.makeSearchable(scan, existing: .leave))
        #expect(Fixtures.texts(searchable)[0].uppercased().contains("HELLO"))
        #expect(!searchable.findString("world", withOptions: .caseInsensitive).isEmpty)
    }

    @Test func ocrLeavesTextPagesAlone() throws {
        let document = try Fixtures.document(["Already text"])
        let result = try PDFOCR.makeSearchable(document, existing: .leave)
        #expect(Fixtures.texts(try Fixtures.roundTrip(result)) == ["Already text"])
    }

    @Test func formFieldsFillAndFlatten() throws {
        let document = try Fixtures.document(["Form"])
        let page = document.page(at: 0)!
        PDFForms.addTextBox(to: page, at: CGPoint(x: 100, y: 400), name: "Name")
        let box = PDFAnnotation(bounds: CGRect(x: 100, y: 300, width: 16, height: 16), forType: .widget, withProperties: nil)
        box.widgetFieldType = .button
        box.widgetControlType = .checkBoxControl
        box.fieldName = "Agree"
        page.addAnnotation(box)

        let fields = PDFForms.fields(in: document)
        #expect(fields.map(\.name) == ["Name", "Agree"])
        #expect(fields.map(\.kind) == [.text, .checkbox])
        PDFForms.setText(fields[0], "Alice Example")
        PDFForms.setChecked(fields[1], true)
        #expect(PDFForms.isChecked(fields[1]))

        let editable = try Fixtures.roundTrip(document)
        let reread = PDFForms.fields(in: editable)
        #expect(PDFForms.text(reread[0]) == "Alice Example")

        let flat = try Fixtures.roundTrip(try PDFForms.flattened(document))
        #expect(flat.page(at: 0)!.annotations.isEmpty)
        #expect(Fixtures.texts(flat)[0].contains("Alice Example"))
        #expect(Fixtures.texts(flat)[0].contains("Form"))
    }

    @Test func textBoxStaysOnThePage() throws {
        let page = try Fixtures.document(["x"]).page(at: 0)!
        let widget = PDFForms.addTextBox(to: page, at: CGPoint(x: 9000, y: -50), name: "Edge")
        #expect(page.bounds(for: .cropBox).contains(widget.bounds))
    }

    @Test func signatureIsDrawnWhereItWasPlaced() throws {
        let document = try Fixtures.document(["Sign below", "Other"])
        let ink = try PDFSign.drawn([[CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 40)], [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 0)]], lineWidth: 12)
        let rect = CGRect(x: 0.4, y: 0.6, width: 0.3, height: 0.12)
        let signed = try Fixtures.roundTrip(try PDFSign.signed(document, placements: [SignaturePlacement(pageIndex: 0, rect: rect, image: ink)]))
        #expect(signed.pageCount == 2)
        #expect(Fixtures.texts(signed) == ["Sign below", "Other"])
        let bitmap = try PDFRender.bitmap(of: signed.page(at: 0)!, dpi: 72, gray: true)
        let pixels = bitmap.data!.assumingMemoryBound(to: UInt8.self)
        func darkCount(in area: CGRect) -> Int {
            var count = 0
            for y in Int(area.minY * 792)..<Int(area.maxY * 792) {
                for x in Int(area.minX * 612)..<Int(area.maxX * 612) where pixels[y * bitmap.bytesPerRow + x] < 128 { count += 1 }
            }
            return count
        }
        #expect(darkCount(in: rect) > 50)
        #expect(darkCount(in: CGRect(x: 0.4, y: 0.85, width: 0.3, height: 0.1)) == 0)
        #expect(throws: (any Error).self) { try PDFSign.signed(document, placements: []) }
    }

    @Test func typedSignatureAndDefaultPlacement() throws {
        let image = try PDFSign.typed("Jane Doe", style: .snell)
        #expect(image.width > image.height)
        #expect(throws: (any Error).self) { try PDFSign.typed("  ", style: .snell) }
        #expect(throws: (any Error).self) { try PDFSign.drawn([]) }
        let rect = PDFSign.defaultRect(imageSize: CGSize(width: 400, height: 100), pageSize: CGSize(width: 612, height: 792))
        #expect(abs(rect.width - 0.28) < 1e-9)
        // Proportions survive the page's own aspect: 0.28 × 612 / 4 points high.
        #expect(abs(rect.height * 792 - 0.28 * 612 / 4) < 0.01)
        #expect(CGRect.unit.contains(rect))
    }

    @Test func scanLayoutAndLooks() throws {
        let fit = PDFScan.layout(pixels: CGSize(width: 1000, height: 2000), pageSize: .fit)
        #expect(fit.page == CGSize(width: 421, height: 842))
        let a4 = PDFScan.layout(pixels: CGSize(width: 2000, height: 1000), pageSize: .a4)
        #expect(a4.page.width > a4.page.height)
        #expect(abs(a4.image.width - a4.page.width) < 0.01)
        #expect(abs(a4.image.midY - a4.page.height / 2) < 0.01)

        let photo = try Fixtures.textImage("Receipt")
        let bw = try PDFScan.applyLook(photo, look: .blackAndWhite)
        #expect(bw.colorSpace?.model == .monochrome)
        let rotated = try PDFScan.rotated(photo, quarterTurns: 1)
        #expect(rotated.width == photo.height && rotated.height == photo.width)
    }

    @Test func scanDocumentBuildsSearchablePages() throws {
        let pages = [ScanPage(image: try Fixtures.textImage("SCANNED PAGE"))]
        let document = try Fixtures.roundTrip(try PDFScan.document(pages, look: .grayscale, pageSize: .letter, searchable: true))
        #expect(document.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 792, height: 612))
        #expect(Fixtures.texts(document)[0].uppercased().contains("SCANNED"))
        #expect(throws: (any Error).self) { try PDFScan.document([], look: .color, pageSize: .fit, searchable: false) }
    }

    @Test func straighteningFindsAPage() throws {
        // A white sheet on a dark background, slightly inset.
        let width = 1200, height = 1600
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.15, green: 0.12, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 200, y: 250, width: 800, height: 1100))
        let straightened = try PDFScan.straightened(context.makeImage()!)
        #expect(straightened.width < width && straightened.height < height)
        #expect(abs(Double(straightened.width) / Double(straightened.height) - 800.0 / 1100.0) < 0.1)
    }
}
