import Testing
import PDFKit
@testable import PDFTools

@Suite struct PageOpsTests {
    @Test func splitGroups() throws {
        #expect(try PDFOps.splitGroups(.everyPage, pageCount: 3) == [[0], [1], [2]])
        #expect(try PDFOps.splitGroups(.every(2), pageCount: 5) == [[0, 1], [2, 3], [4]])
        #expect(try PDFOps.splitGroups(.ranges("1-2, 4-"), pageCount: 5) == [[0, 1], [3, 4]])
        #expect(throws: (any Error).self) { try PDFOps.splitGroups(.every(0), pageCount: 5) }
    }

    @Test func splitKeepsPageContent() throws {
        let document = try Fixtures.document(["A1", "A2", "A3", "A4", "A5"])
        let parts = try PDFOps.split(document, mode: .ranges("1-3, 4-"))
        #expect(parts.map(\.label) == ["1-3", "4-5"])
        #expect(Fixtures.texts(try Fixtures.roundTrip(parts[1].document)) == ["A4", "A5"])
    }

    @Test func mergeKeepsOrderAndAddsBookmarks() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try Fixtures.write(try Fixtures.document(["First 1", "First 2"]), name: "First", in: folder)
        let second = try Fixtures.write(try Fixtures.document(["Second 1"]), name: "Second", in: folder)
        let imageURL = folder.appendingPathComponent("photo.png")
        try PDFSign.pngData(try Fixtures.textImage("Photo", width: 144, height: 72)).write(to: imageURL)

        let merged = try PDFOps.merge([second, imageURL, first], bookmarks: true)
        #expect(merged.pageCount == 4)
        let texts = Fixtures.texts(try Fixtures.roundTrip(merged))
        #expect(texts[0] == "Second 1")
        #expect(texts[2] == "First 1")
        #expect(texts[3] == "First 2")
        // A 144 × 72 pixel image at 72 dpi is a 144 × 72 point page.
        #expect(merged.page(at: 1)?.bounds(for: .mediaBox).size == CGSize(width: 144, height: 72))
        #expect(merged.outlineRoot?.numberOfChildren == 3)
        #expect(merged.outlineRoot?.child(at: 0)?.label == "Second")
    }

    @Test func deleteKeepsTheRest() throws {
        let document = try Fixtures.document(["P1", "P2", "P3", "P4"])
        let result = try PDFOps.deleting([0, 2], from: document)
        #expect(Fixtures.texts(try Fixtures.roundTrip(result)) == ["P2", "P4"])
        #expect(throws: (any Error).self) { try PDFOps.deleting([0, 1, 2, 3], from: document) }
        #expect(document.pageCount == 4)
    }

    @Test func extractInGivenOrder() throws {
        let document = try Fixtures.document(["P1", "P2", "P3"])
        #expect(Fixtures.texts(try Fixtures.roundTrip(try PDFOps.pages([2, 0], of: document))) == ["P3", "P1"])
        #expect(throws: (any Error).self) { try PDFOps.pages([5], of: document) }
    }

    @Test func organizeReordersAndRotates() throws {
        let document = try Fixtures.document(["P1", "P2", "P3"])
        var edits = [PageEdit].original(count: 3)
        edits = edits.moving(edits[2].id, to: edits[0].id)
        edits[0].rotation = 90
        edits[1].rotation = -90
        let result = try Fixtures.roundTrip(try PDFOps.organized(document, edits: edits))
        #expect(Fixtures.texts(result) == ["P3", "P1", "P2"])
        #expect(result.page(at: 0)?.rotation == 90)
        #expect(result.page(at: 1)?.rotation == 270)
        #expect(result.page(at: 2)?.rotation == 0)
        #expect(document.page(at: 2)?.rotation == 0)
    }

    @Test func movingForwardAndBack() {
        let edits = [PageEdit].original(count: 4)
        #expect(edits.moving(edits[0].id, to: edits[2].id).map(\.sourceIndex) == [1, 2, 0, 3])
        #expect(edits.moving(edits[3].id, to: edits[1].id).map(\.sourceIndex) == [0, 3, 1, 2])
        #expect(edits.moving(edits[1].id, to: edits[1].id).map(\.sourceIndex) == [0, 1, 2, 3])
    }
}
