import Testing
@testable import PDFTools

@Suite struct PageRangesTests {
    @Test func parsesMixedRanges() throws {
        #expect(try PageRanges.parse("1-3, 7, 10-", pageCount: 12) == [[0, 1, 2], [6], [9, 10, 11]])
    }

    @Test func acceptsOpenStartDashesAndSeparators() throws {
        #expect(try PageRanges.parse("-2; 4–5\n8", pageCount: 8) == [[0, 1], [3, 4], [7]])
        #expect(try PageRanges.parse(" 3 - 4 ", pageCount: 5) == [[2, 3]])
    }

    @Test func pagesDropsDuplicatesKeepingOrder() throws {
        #expect(try PageRanges.pages("5, 1-3, 2", pageCount: 6) == [4, 0, 1, 2])
    }

    @Test(arguments: ["", "0", "5-3", "13", "abc", "1-2-3", "-", "4-x"])
    func rejectsBadInput(_ text: String) {
        #expect(throws: (any Error).self) { try PageRanges.parse(text, pageCount: 12) }
    }

    @Test func labels() {
        #expect(PageRanges.label(for: [2]) == "3")
        #expect(PageRanges.label(for: [0, 1, 2]) == "1-3")
        #expect(PageRanges.label(for: [0, 4, 6]) == "1,5,7")
        #expect(PageRanges.label(for: []) == "")
    }
}
