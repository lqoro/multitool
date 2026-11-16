import Testing
@testable import TextTools

struct RetrievalTests {
    static let pages = [
        "The lease starts on 1 March 2026 and the rent is 1,200 euros per month.",
        "Pets are not allowed in the apartment. The tenant pays for electricity.",
        "The deposit is two months of rent and is returned within 30 days of the end of the lease.",
    ]

    @Test func passagesKeepPageNumbers() {
        let passages = Retrieval.passages(pages: Self.pages)
        #expect(passages.map(\.page) == [1, 2, 3])
        #expect(passages.map(\.id) == [0, 1, 2])
        let long = Retrieval.passages(pages: [String(repeating: "word ", count: 400)], maxCharacters: 100)
        #expect(long.count > 1 && long.allSatisfy { $0.page == 1 && $0.text.count <= 100 })
    }

    @Test func termsDropStopWordsAndStem() {
        #expect(Retrieval.terms("The pets are allowed") == ["pet", "allowed"])
        #expect(Retrieval.stem("parties") == "party")
        #expect(Retrieval.stem("glass") == "glass")
        #expect(Retrieval.stem("tenant's") == "tenant")
    }

    @Test func ranksTheMatchingPassageFirst() {
        let passages = Retrieval.passages(pages: Self.pages)
        let ranked = Retrieval.rank(query: "Can I keep pets?", passages: passages, limit: 3)
        #expect(ranked.first?.passage.page == 2)
        #expect(ranked.count == 1)
        #expect(Retrieval.rank(query: "deposit returned", passages: passages, limit: 1).first?.passage.page == 3)
        #expect(Retrieval.rank(query: "the a of", passages: passages, limit: 3).isEmpty)
    }

    @Test func rarerTermsWeighMore() {
        let passages = Retrieval.passages(pages: Self.pages)
        // "rent" is on pages 1 and 3; "deposit" only on 3.
        #expect(Retrieval.rank(query: "rent deposit", passages: passages, limit: 2).first?.passage.page == 3)
    }

    @Test func contextFallsBackToSpread() {
        let passages = Retrieval.passages(pages: (1...10).map { "Page number \($0) text." })
        let context = Retrieval.context(for: "what is this about?", passages: passages, limit: 3)
        #expect(context.count == 3)
        #expect(context.map(\.id) == context.map(\.id).sorted())
        #expect(Retrieval.context(for: "?", passages: Array(passages.prefix(2)), limit: 3).count == 2)
    }

    @Test func findIgnoresCaseAndAccents() {
        let passages = Retrieval.passages(pages: ["Le café est fermé.", "Nothing here."])
        #expect(Retrieval.find("CAFE", in: passages).map(\.page) == [1])
        #expect(Retrieval.find("  ", in: passages).isEmpty)
    }

    @Test func citedPages() {
        #expect(Retrieval.citedPages(in: "Rent is due (p. 1). Pets are banned (p. 2).", pageCount: 3) == [1, 2])
        #expect(Retrieval.citedPages(in: "See pages 3 and 1, and p. 3 again.", pageCount: 3) == [3, 1])
        #expect(Retrieval.citedPages(in: "[pp. 2, 9]", pageCount: 3) == [2])
        #expect(Retrieval.citedPages(in: "No pages cited.", pageCount: 3).isEmpty)
    }

    @Test func promptIncludesPagesAndHistory() {
        let passages = Retrieval.passages(pages: Self.pages)
        let prompt = Retrieval.prompt(question: "Pets?", passages: [passages[1]], history: [Exchange(question: "Rent?", answer: "1,200 (p. 1)")])
        #expect(prompt.contains("[p. 2] Pets are not allowed"))
        #expect(prompt.contains("Q: Rent?"))
        #expect(prompt.hasSuffix("Question: Pets?"))
    }

    @Test func passageAnswerWithoutModel() {
        let passages = Retrieval.passages(pages: Self.pages)
        let answer = DocumentAnswerer.passageAnswer(question: "electricity", passages: passages)
        #expect(answer.pages == [2])
        #expect(answer.text.contains("p. 2:"))
        #expect(!answer.usedModel)
        #expect(DocumentAnswerer.passageAnswer(question: "zebra", passages: passages).pages.isEmpty)
        #expect(DocumentAnswerer.orderedPages([passages[2], passages[0], passages[2]]) == [3, 1])
    }
}
