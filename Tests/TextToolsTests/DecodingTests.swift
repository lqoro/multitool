import Testing
import Foundation
@testable import TextTools

struct DecodingTests {
    @Test func eightBitTextFallsBackToWindows1252() {
        // 0x93 / 0x94 are curly quotes in Windows-1252 (control characters in Latin-1).
        let data = Data([0x93, 0x68, 0x69, 0x94])
        #expect(DocumentLoader.decodeText(data) == "\u{201C}hi\u{201D}")
    }

    @Test func utf16NeedsByteOrderMark() {
        #expect(DocumentLoader.decodeText(Data("hi".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }.reduce(into: [0xFF, 0xFE]) { $0.append($1) })) == "hi")
    }
}
