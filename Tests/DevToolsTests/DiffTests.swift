import Testing
@testable import DevTools

struct DiffTests {
    private func kinds(_ result: DiffResult) -> [String] {
        result.rows.map { row in
            switch row {
            case .fold(let n): return "fold\(n)"
            case .line(let l, let r):
                switch (l?.kind, r?.kind) {
                case (.equal?, .equal?): return "="
                case (.removed?, .added?): return "~"
                case (.removed?, nil): return "-"
                case (nil, .added?): return "+"
                default: return "?"
                }
            }
        }
    }

    @Test func splitsLinesOnAllBreaks() {
        #expect(DiffLogic.lines("a\nb") == ["a", "b"])
        #expect(DiffLogic.lines("a\r\nb\rc\n") == ["a", "b", "c"])
        #expect(DiffLogic.lines("a\n\nb") == ["a", "", "b"])
        #expect(DiffLogic.lines("") == [])
        #expect(DiffLogic.lines("\n") == [""])
    }
    @Test func identicalTextsHaveNoChanges() {
        let result = DiffLogic.compare("a\nb\nc", "a\nb\nc")
        #expect(!result.hasChanges)
        #expect(kinds(result) == ["=", "=", "="])
    }
    @Test func bothEmpty() {
        let result = DiffLogic.compare("", "")
        #expect(result.rows.isEmpty)
        #expect(!result.hasChanges)
    }
    @Test func pureInsertionAndDeletion() {
        let added = DiffLogic.compare("", "x\ny")
        #expect((added.added, added.removed) == (2, 0))
        #expect(kinds(added) == ["+", "+"])
        let removed = DiffLogic.compare("x\ny", "")
        #expect((removed.added, removed.removed) == (0, 2))
        #expect(kinds(removed) == ["-", "-"])
    }
    @Test func changedLineIsPairedAndNumbered() {
        let result = DiffLogic.compare("one\ntwo\nthree", "one\n2\nthree")
        #expect(kinds(result) == ["=", "~", "="])
        #expect((result.added, result.removed) == (1, 1))
        if case .line(let l, let r) = result.rows[1] {
            #expect(l?.number == 2 && r?.number == 2)
            #expect(l?.text == "two" && r?.text == "2")
        } else { Issue.record("expected a line row") }
    }
    @Test func insertionInTheMiddleKeepsLineNumbers() {
        let result = DiffLogic.compare("a\nc", "a\nb\nc")
        #expect(kinds(result) == ["=", "+", "="])
        if case .line(let l, let r) = result.rows[2] { #expect(l?.number == 2 && r?.number == 3) } else { Issue.record("row") }
    }
    @Test func moveShowsAsDeleteAndInsert() {
        let result = DiffLogic.compare("a\nb\nc", "b\nc\na")
        #expect(result.added == 1 && result.removed == 1)
    }
    @Test func ignoreWhitespaceTreatsRunsAsEqual() {
        #expect(DiffLogic.compare("a  b\n c", "a b\nc", options: DiffOptions(ignoreWhitespace: true)).hasChanges == false)
        #expect(DiffLogic.compare("a  b", "a b").hasChanges)
    }
    @Test func ignoreCase() {
        #expect(DiffLogic.compare("Hello", "hELLO", options: DiffOptions(ignoreCase: true)).hasChanges == false)
        #expect(DiffLogic.compare("Hello", "hELLO").hasChanges)
    }
    @Test func hideUnchangedFoldsLongRuns() {
        let old = (1...20).map(String.init).joined(separator: "\n")
        let new = old.replacingOccurrences(of: "10", with: "ten")
        let result = DiffLogic.compare(old, new, hideUnchanged: true)
        let folds = kinds(result).filter { $0.hasPrefix("fold") }
        #expect(folds.count == 2)
        #expect(result.rows.count < 20)
    }
    @Test func hideUnchangedKeepsContextAroundChange() {
        let old = (1...20).map(String.init).joined(separator: "\n")
        let new = old.replacingOccurrences(of: "10", with: "ten")
        let rows = kinds(DiffLogic.compare(old, new, hideUnchanged: true))
        #expect(rows == ["fold6", "=", "=", "=", "~", "=", "=", "=", "fold7"])
    }
    @Test func hideUnchangedWithNoChangesFoldsEverything() {
        let rows = kinds(DiffLogic.compare("a\nb\nc\nd\ne\nf\ng\nh", "a\nb\nc\nd\ne\nf\ng\nh", hideUnchanged: true))
        #expect(rows == ["fold8"])
    }
    @Test func minimalEditScriptOnClassicExample() {
        // Myers' paper example: ABCABBA -> CBABAC has edit distance 5.
        let result = DiffLogic.compare("A\nB\nC\nA\nB\nB\nA", "C\nB\nA\nB\nA\nC")
        #expect(result.added + result.removed == 5)
    }
    @Test func opsReconstructBothTexts() {
        let a = Array("ABCABBA").map { Int($0.asciiValue!) }, b = Array("CBABAC").map { Int($0.asciiValue!) }
        let (ops, approximate) = DiffLogic.diffOps(a, b)
        #expect(!approximate)
        var rebuiltOld: [Int] = [], rebuiltNew: [Int] = []
        for op in ops {
            switch op {
            case .equal(let o, let n): rebuiltOld.append(a[o]); rebuiltNew.append(b[n])
            case .delete(let o): rebuiltOld.append(a[o])
            case .insert(let n): rebuiltNew.append(b[n])
            }
        }
        #expect(rebuiltOld == a && rebuiltNew == b)
    }
    @Test func randomisedOpsAlwaysReconstruct() {
        var generator = SeededGenerator(seed: 99)
        for _ in 0..<200 {
            let a = (0..<Int.random(in: 0...25, using: &generator)).map { _ in Int.random(in: 0..<4, using: &generator) }
            let b = (0..<Int.random(in: 0...25, using: &generator)).map { _ in Int.random(in: 0..<4, using: &generator) }
            let (ops, _) = DiffLogic.diffOps(a, b)
            var oldSide: [Int] = [], newSide: [Int] = []
            for op in ops {
                switch op {
                case .equal(let o, let n): #expect(a[o] == b[n]); oldSide.append(a[o]); newSide.append(b[n])
                case .delete(let o): oldSide.append(a[o])
                case .insert(let n): newSide.append(b[n])
                }
            }
            #expect(oldSide == a && newSide == b)
        }
    }
    @Test func hugeDifferenceIsFlaggedApproximate() {
        let a = Array(0..<4_000), b = Array(10_000..<14_000)
        let (ops, approximate) = DiffLogic.diffOps(a, b)
        #expect(approximate)
        #expect(ops.count == 8_000)
    }
    @Test func largeSimilarFilesStayFast() {
        let old = (0..<50_000).map { "line \($0)" }
        var new = old
        new[25_000] = "changed"
        new.insert("extra", at: 40_000)
        let result = DiffLogic.compare(old.joined(separator: "\n"), new.joined(separator: "\n"))
        #expect(result.added == 2 && result.removed == 1)
        #expect(!result.isApproximate)
    }
    @Test func tokensSplitWordsSpacesAndPunctuation() {
        #expect(DiffLogic.tokens("foo_bar  (1)") == [0..<7, 7..<9, 9..<10, 10..<11, 11..<12])
        #expect(DiffLogic.tokens("").isEmpty)
    }
    @Test func wordHighlightsMarkOnlyChangedWords() {
        let (old, new) = DiffLogic.wordHighlights("the quick fox", "the slow fox")
        #expect(old == [4..<9])
        #expect(new == [4..<8])
    }
    @Test func wordHighlightsSkipVeryLongLines() {
        let long = (0..<500).map { "w\($0)" }.joined(separator: " ")
        #expect(DiffLogic.wordHighlights(long, long + " x").0.isEmpty)
    }
    @Test func unifiedOutputHasHeaderAndHunk() {
        let out = DiffLogic.unified("a\nb\nc\n", "a\nB\nc\n")
        #expect(out == "--- original\n+++ changed\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n")
    }
    @Test func unifiedIsEmptyWithoutChanges() {
        #expect(DiffLogic.unified("a\nb", "a\nb") == "")
    }
    @Test func unifiedHunkCountsForPureAdditions() {
        let out = DiffLogic.unified("", "x\ny\n")
        #expect(out.contains("@@ -0,0 +1,2 @@"))
        #expect(out.contains("+x\n+y"))
    }
    @Test func unifiedSplitsDistantChanges() {
        let old = (1...30).map(String.init).joined(separator: "\n")
        let new = old.replacingOccurrences(of: "\n2\n", with: "\ntwo\n").replacingOccurrences(of: "\n28\n", with: "\ntwenty-eight\n")
        let hunks = DiffLogic.unified(old, new).split(separator: "\n").filter { $0.hasPrefix("@@") }
        #expect(hunks.count == 2)
    }
    @Test func unifiedUsesCustomNames() {
        #expect(DiffLogic.unified("a", "b", oldName: "x.txt", newName: "y.txt").hasPrefix("--- x.txt\n+++ y.txt\n"))
    }
}
