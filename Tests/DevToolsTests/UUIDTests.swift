import Foundation
import Testing
@testable import DevTools

struct UUIDTests {
    @Test func v4HasVersionAndVariantBits() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let bytes = UUIDLogic.v4(using: &generator)
            #expect(bytes.count == 16)
            #expect(bytes[6] >> 4 == 4)
            #expect(bytes[8] >> 6 == 0b10)
        }
    }
    @Test func v4IsDeterministicForSeededGenerator() {
        var a = SeededGenerator(seed: 7), b = SeededGenerator(seed: 7)
        #expect(UUIDLogic.v4(using: &a) == UUIDLogic.v4(using: &b))
    }
    @Test func v7LayoutMatchesSpec() {
        let bytes = UUIDLogic.v7(milliseconds: 0x0123_4567_89AB, randA: 0xFABC, randB: UInt64.max)
        #expect(Array(bytes[0..<6]) == [0x01, 0x23, 0x45, 0x67, 0x89, 0xAB])
        #expect(bytes[6] == 0x7A)
        #expect(bytes[7] == 0xBC)
        #expect(bytes[8] == 0xBF)
    }
    @Test func v7SequenceSortsWithinOneMillisecond() {
        var sequence = UUIDLogic.V7Sequence()
        var generator = SeededGenerator(seed: 1)
        let strings = (0..<5_000).map { _ in UUIDLogic.format(sequence.next(milliseconds: 1_700_000_000_000, using: &generator)) }
        #expect(strings == strings.sorted())
        #expect(Set(strings).count == strings.count)
    }
    @Test func v7SequenceNeverGoesBackwardsIfClockDoes() {
        var sequence = UUIDLogic.V7Sequence()
        var generator = SeededGenerator(seed: 2)
        let first = UUIDLogic.format(sequence.next(milliseconds: 2_000, using: &generator))
        let second = UUIDLogic.format(sequence.next(milliseconds: 1_000, using: &generator))
        #expect(first < second)
    }
    @Test func formatOptions() {
        let bytes: [UInt8] = [0xAB, 0xCD, 0xEF, 0x01, 0x23, 0x45, 0x67, 0x89, 0x0A, 0xBC, 0xDE, 0xF0, 0x12, 0x34, 0x56, 0x78]
        #expect(UUIDLogic.format(bytes) == "abcdef01-2345-6789-0abc-def012345678")
        #expect(UUIDLogic.format(bytes, uppercase: true, hyphens: false) == "ABCDEF0123456789 0ABCDEF012345678".replacingOccurrences(of: " ", with: ""))
    }
    @Test func generateCountsAndClamps() {
        #expect(UUIDLogic.generate(.v4, count: 5, uppercase: false, hyphens: true).count == 5)
        #expect(UUIDLogic.generate(.v4, count: 0, uppercase: false, hyphens: true).count == 1)
        #expect(UUIDLogic.generate(.v4, count: 999_999, uppercase: false, hyphens: true).count == UUIDLogic.maxCount)
    }
    @Test func generatedV4InspectsAsV4() {
        let id = UUIDLogic.generate(.v4, count: 1, uppercase: true, hyphens: false)[0]
        #expect(id.count == 32)
        #expect(UUIDLogic.inspect(id)?.version == 4)
    }
    @Test func generatedV7CarriesTheGivenTime() {
        let now = Date(timeIntervalSince1970: 1_700_000_000.123)
        let id = UUIDLogic.generate(.v7, count: 1, uppercase: false, hyphens: true, now: now)[0]
        let info = UUIDLogic.inspect(id)
        #expect(info?.version == 7)
        #expect(abs((info?.timestamp?.timeIntervalSince1970 ?? 0) - 1_700_000_000.123) < 0.002)
    }
    @Test func parseAcceptsManyShapes() {
        let canonical = "123e4567-e89b-12d3-a456-426614174000"
        let expected = UUIDLogic.parse(canonical)
        #expect(expected?.count == 16)
        #expect(UUIDLogic.parse(canonical.uppercased()) == expected)
        #expect(UUIDLogic.parse("{\(canonical)}") == expected)
        #expect(UUIDLogic.parse("urn:uuid:\(canonical)") == expected)
        #expect(UUIDLogic.parse(canonical.replacingOccurrences(of: "-", with: "")) == expected)
        #expect(UUIDLogic.parse("  \(canonical)\n") == expected)
    }
    @Test func parseRejectsBadInput() {
        #expect(UUIDLogic.parse("") == nil)
        #expect(UUIDLogic.parse("123e4567-e89b-12d3-a456-42661417400") == nil)
        #expect(UUIDLogic.parse("123e4567e89b-12d3-a456-426614174000") == nil)
        #expect(UUIDLogic.parse("zzze4567-e89b-12d3-a456-426614174000") == nil)
    }
    @Test func inspectNilAndMax() {
        #expect(UUIDLogic.inspect("00000000-0000-0000-0000-000000000000")?.versionName.contains("Nil") == true)
        #expect(UUIDLogic.inspect("ffffffff-ffff-ffff-ffff-ffffffffffff")?.versionName.contains("Max") == true)
    }
    @Test func inspectVersion1Timestamp() {
        // Example from RFC 9562 appendix: C232AB00-9414-11EC-B3C8-9F6BDECED846 is 2022-02-22 19:22:22 UTC.
        let info = UUIDLogic.inspect("C232AB00-9414-11EC-B3C8-9F6BDECED846")
        #expect(info?.version == 1)
        #expect(abs((info?.timestamp?.timeIntervalSince1970 ?? 0) - 1_645_557_742) < 1)
    }
    @Test func inspectVersion6Timestamp() {
        // RFC 9562 appendix: 1EC9414C-232A-6B00-B3C8-9F6BDECED846 is the same instant as the v1 example.
        let info = UUIDLogic.inspect("1EC9414C-232A-6B00-B3C8-9F6BDECED846")
        #expect(info?.version == 6)
        #expect(abs((info?.timestamp?.timeIntervalSince1970 ?? 0) - 1_645_557_742) < 1)
    }
    @Test func inspectVersion7Timestamp() {
        let info = UUIDLogic.inspect("017F22E2-79B0-7CC3-98C4-DC0C0C07398F")
        #expect(info?.version == 7)
        #expect(info?.timestamp == Date(timeIntervalSince1970: 1_645_557_742.000))
    }
    @Test func inspectVersion4HasNoTimestamp() {
        let info = UUIDLogic.inspect("123e4567-e89b-42d3-a456-426614174000")
        #expect(info?.version == 4)
        #expect(info?.timestamp == nil)
        #expect(info?.variant.contains("RFC") == true)
    }
    @Test func inspectLegacyVariantsHaveNoVersion() {
        #expect(UUIDLogic.inspect("123e4567-e89b-12d3-0456-426614174000")?.version == nil)
        #expect(UUIDLogic.inspect("123e4567-e89b-12d3-c456-426614174000")?.variant.contains("Microsoft") == true)
    }
    @Test func inspectRejectsGarbage() {
        #expect(UUIDLogic.inspect("not a uuid") == nil)
    }
}

/// Small deterministic generator for tests (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
