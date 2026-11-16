import Testing
import PDFKit
import KitCore
@testable import PDFTools

@Suite struct CropCompressTests {
    @Test func cropChangesThePageSize() throws {
        let document = try Fixtures.document(["Label", "Label 2"])
        let page = document.page(at: 0)!
        let rect = PDFCrop.rect(of: CropSize.label4x6.points!, centeredOn: CGPoint(x: 0.5, y: 0.5), pageSize: PageGeometry.displaySize(of: page))
        let cropped = try Fixtures.roundTrip(try PDFCrop.cropped(document, to: rect))
        for index in 0..<2 {
            let media = cropped.page(at: index)!.bounds(for: .mediaBox)
            #expect(abs(media.width - 288) < 0.5 && abs(media.height - 432) < 0.5)
        }
        #expect(document.page(at: 0)!.bounds(for: .mediaBox).width == 612)
    }

    @Test func cropOnlyShownPage() throws {
        let document = try Fixtures.document(["A", "B"])
        let cropped = try PDFCrop.cropped(document, to: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), onlyPage: 1)
        #expect(cropped.page(at: 0)!.bounds(for: .mediaBox).width == 612)
        #expect(abs(cropped.page(at: 1)!.bounds(for: .mediaBox).width - 306) < 0.5)
        #expect(throws: (any Error).self) { try PDFCrop.cropped(document, to: .unit, onlyPage: 5) }
    }

    @Test func trimFindsContent() throws {
        let document = try Fixtures.document(["Hello"])
        let bounds = try #require(try PDFCrop.contentBounds(of: document.page(at: 0)!))
        #expect(bounds.width < 0.5 && bounds.height < 0.2)
        #expect(bounds.minY < 0.2)
        let blank = try PDFRender.singlePage(size: CGSize(width: 200, height: 200)) { _ in }
        #expect(try PDFCrop.contentBounds(of: blank) == nil)
    }

    @Test func compressShrinksImageHeavyPDF() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let heavy = PDFDocument()
        heavy.insert(try PDFRender.imagePage(Fixtures.noiseImage(), size: CGSize(width: 612, height: 612), jpegQuality: nil), at: 0)
        let input = try Fixtures.write(heavy, name: "heavy", in: folder)
        for keepText in [true, false] {
            let output = folder.appendingPathComponent("out-\(keepText).pdf")
            let smaller = try PDFCompress.compressFile(input, to: output, quality: .low, keepText: keepText)
            #expect(smaller)
            #expect(fileSize(output) < fileSize(input) / 2)
            #expect(PDFDocument(url: output)?.pageCount == 1)
        }
    }

    @Test func compressKeepsOriginalWhenNotSmaller() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try Fixtures.write(try Fixtures.document(["Just text"]), name: "text", in: folder)
        let output = folder.appendingPathComponent("out.pdf")
        let smaller = try PDFCompress.compressFile(input, to: output, quality: .high, keepText: false)
        if !smaller { #expect(try Data(contentsOf: output) == Data(contentsOf: input)) }
        #expect(fileSize(output) <= fileSize(input))
    }
}
