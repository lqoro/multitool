import Testing
@testable import DevTools

struct JSONFormatterTests {
    private func ok(_ text: String, _ style: JSONStyle, sort: Bool = false) -> String? {
        if case .success(let value) = JSONFormatter.format(text, style: style, sortKeys: sort) { return value }
        return nil
    }
    private func failure(_ text: String) -> JSONError? {
        if case .failure(let error) = JSONFormatter.format(text, style: .minified) { return error }
        return nil
    }

    @Test func prettyPrintsWithTwoSpaces() {
        #expect(ok(#"{"a":1,"b":[1,2]}"#, .pretty(.two)) == "{\n  \"a\": 1,\n  \"b\": [\n    1,\n    2\n  ]\n}")
    }
    @Test func fourSpacesAndTabs() {
        #expect(ok(#"{"a":1}"#, .pretty(.four)) == "{\n    \"a\": 1\n}")
        #expect(ok(#"{"a":1}"#, .pretty(.tab)) == "{\n\t\"a\": 1\n}")
    }
    @Test func minifiesAndDropsWhitespace() {
        #expect(ok("{ \"a\" : [ 1 , 2 ] ,\n \"b\" : null }", .minified) == #"{"a":[1,2],"b":null}"#)
    }
    @Test func emptyContainersStayCompact() {
        #expect(ok("{\"a\":{},\"b\":[]}", .pretty(.two)) == "{\n  \"a\": {},\n  \"b\": []\n}")
    }
    @Test func keepsNumberSpellingExactly() {
        #expect(ok("[1.0, 1e10, -0, 12345678901234567890123]", .minified) == "[1.0,1e10,-0,12345678901234567890123]")
    }
    @Test func keepsKeyOrderAndDuplicatesUnlessSorted() {
        #expect(ok(#"{"b":1,"a":2,"b":3}"#, .minified) == #"{"b":1,"a":2,"b":3}"#)
        #expect(ok(#"{"b":1,"a":2,"b":3}"#, .minified, sort: true) == #"{"a":2,"b":1,"b":3}"#)
    }
    @Test func sortsNestedObjects() {
        #expect(ok(#"{"z":{"y":1,"x":2},"a":0}"#, .minified, sort: true) == #"{"a":0,"z":{"x":2,"y":1}}"#)
    }
    @Test func keepsEscapesInStrings() {
        #expect(ok(#"{"a":"line\nbreak é \"q\""}"#, .minified) == #"{"a":"line\nbreak é \"q\""}"#)
    }
    @Test func acceptsScalarDocuments() {
        #expect(ok("  42  ", .minified) == "42")
        #expect(ok("\"hi\"", .minified) == "\"hi\"")
        #expect(ok("true", .minified) == "true")
    }
    @Test func emptyInputIsAnError() {
        #expect(failure("   ") != nil)
        #expect(failure("") != nil)
    }
    @Test func reportsLineAndColumnOfTrailingComma() {
        let error = failure("{\n  \"a\": 1,\n}")
        #expect(error?.line == 3)
        #expect(error?.message.contains("Trailing comma") == true)
    }
    @Test func reportsSingleQuotes() {
        let error = failure("{'a': 1}")
        #expect(error?.line == 1)
        #expect(error?.column == 2)
    }
    @Test func reportsUnclosedObjectAtItsOpening() {
        let error = failure("[1,\n {\"a\": 1")
        #expect(error?.line == 2)
        #expect(error?.column == 2)
    }
    @Test func reportsTextAfterDocument() {
        #expect(failure("{} x")?.column == 4)
    }
    @Test func rejectsBadNumbers() {
        #expect(failure("01") != nil)
        #expect(failure("1.") != nil)
        #expect(failure("-") != nil)
        #expect(failure("1e") != nil)
    }
    @Test func rejectsBadLiteralsAndEscapes() {
        #expect(failure("True") != nil)
        #expect(failure("NaN") != nil)
        #expect(failure(#""\x""#) != nil)
        #expect(failure(#""\u12G4""#) != nil)
    }
    @Test func rejectsRawTabInString() {
        #expect(failure("\"a\tb\"") != nil)
    }
    @Test func rejectsUnclosedString() {
        #expect(failure("\"abc") != nil)
    }
    @Test func columnCountsCharactersNotBytes() {
        #expect(failure("{\"é\": x}")?.column == 7)
    }
    @Test func rejectsDeepNesting() {
        let deep = String(repeating: "[", count: 600) + String(repeating: "]", count: 600)
        #expect(failure(deep) != nil)
        let fine = String(repeating: "[", count: 150) + String(repeating: "]", count: 150)
        #expect(failure(fine) == nil)
    }
}
