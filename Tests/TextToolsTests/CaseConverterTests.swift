import Testing
@testable import TextTools

struct CaseConverterTests {
    private func convert(_ text: String, _ style: TextCase) -> String { CaseConverter.convert(text, to: style) }

    @Test func hasTwelveStyles() {
        #expect(TextCase.allCases.count == 12)
    }

    @Test func upperAndLower() {
        #expect(convert("Hello World", .upper) == "HELLO WORLD")
        #expect(convert("Hello World", .lower) == "hello world")
    }

    @Test func titleCase() {
        #expect(convert("the lord of the rings", .title) == "The Lord of the Rings")
        #expect(convert("a tale of two cities", .title) == "A Tale of Two Cities")
        #expect(convert("what it is about", .title) == "What It Is About")
        #expect(convert("star wars: a new hope", .title) == "Star Wars: A New Hope")
        #expect(convert("my iPhone and NASA", .title) == "My iPhone and NASA")
        #expect(convert("THE QUICK FOX", .title) == "The Quick Fox")
        #expect(convert("state-of-the-art design", .title) == "State-of-the-Art Design")
        #expect(convert("one\ntwo of", .title) == "One\nTwo Of")
    }

    @Test func sentenceCase() {
        #expect(convert("HELLO WORLD. HOW ARE YOU?", .sentence) == "Hello world. How are you?")
        #expect(convert("this is fine. i think so", .sentence) == "This is fine. I think so")
        #expect(convert("i'm on my iPhone", .sentence) == "I'm on my iPhone")
        #expect(convert("first\nsecond", .sentence) == "First\nSecond")
    }

    @Test func programmingStyles() {
        #expect(convert("getHTTPResponse", .snake) == "get_http_response")
        #expect(convert("hello world", .camel) == "helloWorld")
        #expect(convert("hello world", .pascal) == "HelloWorld")
        #expect(convert("some-value_here", .constant) == "SOME_VALUE_HERE")
        #expect(convert("Some Value", .kebab) == "some-value")
        #expect(convert("Some Value", .dot) == "some.value")
        #expect(convert("version2Beta", .snake) == "version_2_beta")
        #expect(convert("don't stop", .camel) == "dontStop")
    }

    @Test func eachLineConvertedOnItsOwn() {
        #expect(convert("first name\n  last name", .snake) == "first_name\n  last_name")
    }

    @Test func wordSplitting() {
        #expect(CaseConverter.words(in: "XMLHttpRequest") == ["xml", "http", "request"])
        #expect(CaseConverter.words(in: "  a--b__c  ") == ["a", "b", "c"])
        #expect(CaseConverter.words(in: "").isEmpty)
    }

    @Test func alternatingAndInverse() {
        #expect(convert("hello world", .alternating) == "hElLo WoRlD")
        #expect(convert("Hello World 1", .inverse) == "hELLO wORLD 1")
    }
}
