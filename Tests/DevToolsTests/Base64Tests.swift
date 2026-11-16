import Foundation
import Testing
@testable import DevTools

struct Base64Tests {
    private func decoded(_ text: String) -> Base64Codec.Decoded? {
        if case .success(let value) = Base64Codec.decode(text) { return value }
        return nil
    }
    private func text(_ string: String) -> Data { Data(string.utf8) }

    @Test func encodesStandard() {
        #expect(Base64Codec.encode(text("hello")) == "aGVsbG8=")
        #expect(Base64Codec.encode(Data()) == "")
    }
    @Test func urlSafeUsesDashUnderscoreAndNoPadding() {
        let data = Data([0xFB, 0xFF, 0xBF])
        #expect(Base64Codec.encode(data) == "+/+/")
        #expect(Base64Codec.encode(data, urlSafe: true) == "-_-_")
        #expect(Base64Codec.encode(text("a"), urlSafe: true) == "YQ")
    }
    @Test func wrapsAtLineLength() {
        let data = Data(repeating: 0x41, count: 60)
        let wrapped = Base64Codec.encode(data, wrap: 76)
        let lines = wrapped.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].count == 76)
        #expect(Base64Codec.encode(data, wrap: 64).split(separator: "\n").map(\.count) == [64, 16])
    }
    @Test func doesNotWrapShortText() {
        #expect(!Base64Codec.encode(text("hi"), wrap: 76).contains("\n"))
    }
    @Test func dataURIHasPrefix() {
        #expect(Base64Codec.dataURI(text("hi"), mimeType: "text/plain") == "data:text/plain;base64,aGk=")
    }
    @Test func decodesStandardAndUrlSafe() {
        #expect(decoded("aGVsbG8=")?.data == text("hello"))
        #expect(decoded("-_-_")?.data == Data([0xFB, 0xFF, 0xBF]))
        #expect(decoded("+/+/")?.data == Data([0xFB, 0xFF, 0xBF]))
    }
    @Test func decodesWithoutPaddingAndWithWhitespace() {
        #expect(decoded("aGVsbG8")?.data == text("hello"))
        #expect(decoded("aGVs\n bG8=\n")?.data == text("hello"))
    }
    @Test func decodesDataURI() {
        let result = decoded("data:image/png;base64,aGk=")
        #expect(result?.data == text("hi"))
        #expect(result?.mimeType == "image/png")
        #expect(decoded("data:;base64,aGk=")?.mimeType == nil)
    }
    @Test func rejectsNonBase64DataURI() {
        #expect(decoded("data:text/plain,hello") == nil)
        #expect(decoded("data:text/plain;base64") == nil)
    }
    @Test func reportsPositionOfBadCharacter() {
        if case .failure(let error) = Base64Codec.decode("aGV$bG8=") { #expect(error.position == 4) } else { Issue.record("expected failure") }
    }
    @Test func rejectsDataAfterPadding() {
        if case .failure(let error) = Base64Codec.decode("aG=Vs") { #expect(error.position == 4) } else { Issue.record("expected failure") }
    }
    @Test func rejectsImpossibleLength() {
        #expect(decoded("a") == nil)
        #expect(decoded("aGVsb") == nil)
    }
    @Test func emptyDecodesToEmptyData() {
        #expect(decoded("")?.data == Data())
    }
    @Test func roundTripsAllBytes() {
        let data = Data((0...255).map(UInt8.init))
        for urlSafe in [false, true] {
            #expect(decoded(Base64Codec.encode(data, urlSafe: urlSafe, wrap: 64))?.data == data)
        }
    }
}
