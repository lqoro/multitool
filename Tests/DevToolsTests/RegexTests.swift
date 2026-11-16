import Foundation
import Testing
@testable import DevTools

struct RegexTests {
    private func run(_ pattern: String, _ text: String, flags: RegexFlags = RegexFlags(), replace: String? = nil) -> RegexOutcome {
        RegexLogic.run(pattern: pattern, flags: flags, text: text, replacement: replace)
    }

    @Test func emptyPatternGivesNoMatches() {
        let outcome = run("", "abc")
        #expect(outcome.matches.isEmpty && outcome.patternError == nil)
    }
    @Test func findsAllMatchesWithRanges() {
        let outcome = run(#"\d+"#, "a1 b22 c333")
        #expect(outcome.matches.map(\.text) == ["1", "22", "333"])
        #expect(outcome.matches.map(\.range.location) == [1, 4, 8])
        #expect(outcome.matches.map(\.index) == [1, 2, 3])
        #expect(outcome.totalMatches == 3)
    }
    @Test func flagsChangeBehaviour() {
        #expect(run("abc", "ABC").matches.isEmpty)
        #expect(run("abc", "ABC", flags: RegexFlags(ignoreCase: true)).matches.count == 1)
        #expect(run("^b", "a\nb").matches.isEmpty)
        #expect(run("^b", "a\nb", flags: RegexFlags(multiline: true)).matches.count == 1)
        #expect(run("a.b", "a\nb").matches.isEmpty)
        #expect(run("a.b", "a\nb", flags: RegexFlags(dotMatchesNewline: true)).matches.count == 1)
        #expect(run("a b", "ab", flags: RegexFlags(extended: true)).matches.count == 1)
    }
    @Test func capturesNumberedGroupsIncludingUnmatchedOnes() {
        let outcome = run(#"(a)|(b)"#, "b")
        let groups = outcome.matches[0].groups
        #expect(groups.count == 2)
        #expect(groups[0].text == nil && groups[0].range == nil)
        #expect(groups[1].text == "b")
    }
    @Test func namedGroupsAreReported() {
        let outcome = run(#"(?<year>\d{4})-(?<month>\d{2})"#, "2024-05")
        let groups = outcome.matches[0].groups
        #expect(groups.map(\.name) == ["year", "month"])
        #expect(groups.map(\.text) == ["2024", "05"])
    }
    @Test func groupNamesSkipLookbehindClassesAndEscapes() {
        #expect(RegexLogic.groupNames(in: #"(?<=a)(?<n>b)"#) == [1: "n"])
        #expect(RegexLogic.groupNames(in: #"[(]\((?<x>.)"#) == [1: "x"])
        #expect(RegexLogic.groupNames(in: #"(?:a)(b)(?<c>d)"#) == [1: nil, 2: "c"].compactMapValues { $0 })
        #expect(RegexLogic.groupNames(in: #"\Q(\E(?<k>z)"#) == [1: "k"])
        #expect(RegexLogic.groupNames(in: #"(?<!a)b"#).isEmpty)
    }
    @Test func replacementWithNumberedAndNamedGroups() {
        #expect(run(#"(\w+)@(\w+)"#, "me@site", replace: "$2 at $1").replaced == "site at me")
        #expect(run(#"(?<u>\w+)@"#, "me@site", replace: "${u}!@").replaced == "me!@site")
        #expect(run(#"b"#, "abc", replace: "[$0]").replaced == "a[b]c")
    }
    @Test func replacementEscapes() {
        #expect(run("b", "abc", replace: #"\n"#).replaced == "a\nc")
        #expect(run("b", "abc", replace: #"\t"#).replaced == "a\tc")
        #expect(run("b", "abc", replace: "$$").replaced == "a$c")
        #expect(run("b", "abc", replace: #"\\"#).replaced == "a\\c")
        #expect(run("b", "abc", replace: #"\$"#).replaced == "a$c")
    }
    @Test func replacementWithMissingGroupIsEmpty() {
        #expect(run("b", "abc", replace: "[$5]").replaced == "a[]c")
        #expect(run("b", "abc", replace: "[${nope}]").replaced == "a[]c")
    }
    @Test func twoDigitGroupOnlyWhenItExists() {
        #expect(run(#"(a)"#, "a", replace: "$10").replaced == "a0")
    }
    @Test func replaceNilWhenNotAsked() {
        #expect(run("a", "a").replaced == nil)
    }
    @Test func replaceWithEmptyTemplateDeletes() {
        #expect(run("b", "abcb", replace: "").replaced == "ac")
    }
    @Test func unicodeRangesAreUTF16() {
        let outcome = run("b", "😀b")
        #expect(outcome.matches[0].range == NSRange(location: 2, length: 1))
    }
    @Test func zeroLengthMatchesDoNotLoopForever() {
        let outcome = run("x*", "ab")
        #expect(outcome.totalMatches == 3)
    }
    @Test func invalidPatternReportsReason() {
        #expect(run("(", "a").patternError == "A ( is never closed. Add a ).")
        #expect(run(")", "a").patternError?.contains(")") == true)
        #expect(run("[a", "a").patternError?.contains("[") == true)
        #expect(run("*a", "a").patternError?.contains("nothing before") == true)
        #expect(run(#"a\"#, "a").patternError?.contains("backslash") == true)
        #expect(run("a{2,1}", "a").patternError != nil)
    }
    @Test func explainIgnoresBracketsInsideClassesAndEscapes() {
        #expect(!RegexLogic.explain(#"[(]\("#).contains("never closed"))
    }
    @Test func matchLimitCapsListButCountsAll() {
        let outcome = run("a", String(repeating: "a", count: RegexLogic.matchLimit + 50))
        #expect(outcome.matches.count == RegexLogic.matchLimit)
        #expect(outcome.totalMatches == RegexLogic.matchLimit + 50)
    }
    @Test func catastrophicPatternTimesOut() {
        let started = Date()
        let outcome = RegexLogic.run(pattern: #"(a+)+$"#, flags: RegexFlags(), text: String(repeating: "a", count: 40) + "!", timeLimit: 0.3)
        #expect(outcome.timedOut)
        #expect(Date().timeIntervalSince(started) < 5)
    }
    @Test func matchListIsOnePerLine() {
        #expect(RegexLogic.matchList(run(#"\d"#, "1a2").matches) == "1\n2")
    }
}
