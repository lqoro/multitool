import Foundation
import Testing
@testable import DevTools

struct TimestampTests {
    private let utc = TimestampLogic.utc

    @Test func detectsUnitByMagnitude() {
        #expect(TimestampLogic.detectUnit(1_700_000_000) == .seconds)
        #expect(TimestampLogic.detectUnit(1_700_000_000_000) == .milliseconds)
        #expect(TimestampLogic.detectUnit(1_700_000_000_000_000) == .microseconds)
        #expect(TimestampLogic.detectUnit(1_700_000_000_000_000_000) == .nanoseconds)
        #expect(TimestampLogic.detectUnit(-1_700_000_000_000) == .milliseconds)
    }
    @Test func parsesNumbersInEachUnit() {
        #expect(TimestampLogic.parse("1700000000")?.instant == Instant(seconds: 1_700_000_000))
        #expect(TimestampLogic.parse("1700000000123")?.instant == Instant(seconds: 1_700_000_000, nanos: 123_000_000))
        #expect(TimestampLogic.parse("1700000000123456")?.instant == Instant(seconds: 1_700_000_000, nanos: 123_456_000))
        #expect(TimestampLogic.parse("1700000000123456789")?.instant == Instant(seconds: 1_700_000_000, nanos: 123_456_789))
        #expect(TimestampLogic.parse("1700000000")?.unit == .seconds)
    }
    @Test func explicitUnitOverridesDetection() {
        #expect(TimestampLogic.parse("1700000000", unit: .milliseconds)?.instant == Instant(seconds: 1_700_000, nanos: 0))
    }
    @Test func parsesDecimalSeconds() {
        #expect(TimestampLogic.parse("1700000000.5")?.instant == Instant(seconds: 1_700_000_000, nanos: 500_000_000))
        #expect(TimestampLogic.parse("1700000000.123456789")?.instant == Instant(seconds: 1_700_000_000, nanos: 123_456_789))
    }
    @Test func parsesNegativeTimestamps() {
        #expect(TimestampLogic.parse("-1")?.instant == Instant(seconds: -1))
        #expect(TimestampLogic.parse("-1500", unit: .milliseconds)?.instant == Instant(seconds: -2, nanos: 500_000_000))
    }
    @Test func ignoresSeparatorsInNumbers() {
        #expect(TimestampLogic.parse("1_700_000_000")?.instant.seconds == 1_700_000_000)
        #expect(TimestampLogic.parse("1,700,000,000")?.instant.seconds == 1_700_000_000)
    }
    @Test func rejectsNonsense() {
        #expect(TimestampLogic.parse("") == nil)
        #expect(TimestampLogic.parse("hello") == nil)
        #expect(TimestampLogic.parse("12abc") == nil)
        #expect(TimestampLogic.parse("1.2.3") == nil)
        #expect(TimestampLogic.parse("99999999999999999999") == nil)
        #expect(TimestampLogic.parse("2024-13-01") == nil)
        #expect(TimestampLogic.parse("2024-02-30T10:00:00Z") == nil)
        #expect(TimestampLogic.parse("2024-01-01T25:00:00Z") == nil)
    }
    @Test func parsesISOWithZone() {
        let parsed = TimestampLogic.parse("2023-11-14T22:13:20Z", zone: utc)
        #expect(parsed?.instant == Instant(seconds: 1_700_000_000))
        #expect(parsed?.assumedLocal == false)
        #expect(TimestampLogic.parse("2023-11-15T00:13:20+02:00")?.instant == Instant(seconds: 1_700_000_000))
        #expect(TimestampLogic.parse("2023-11-14T17:13:20-0500")?.instant == Instant(seconds: 1_700_000_000))
    }
    @Test func isoFractionKeepsNanoseconds() {
        #expect(TimestampLogic.parse("2023-11-14T22:13:20.123456789Z")?.instant == Instant(seconds: 1_700_000_000, nanos: 123_456_789))
        #expect(TimestampLogic.parse("2023-11-14T22:13:20,5Z")?.instant.nanos == 500_000_000)
    }
    @Test func dateWithoutZoneUsesGivenZoneAndFlagsIt() {
        let ny = TimeZone(identifier: "America/New_York")!
        let parsed = TimestampLogic.parse("2023-11-14 17:13:20", zone: ny)
        #expect(parsed?.instant == Instant(seconds: 1_700_000_000))
        #expect(parsed?.assumedLocal == true)
        #expect(TimestampLogic.parse("2023-11-14", zone: utc)?.instant == Instant(seconds: 1_699_920_000))
    }
    @Test func parsesRFC2822AndHTTPDates() {
        #expect(TimestampLogic.parse("Tue, 14 Nov 2023 22:13:20 +0000")?.instant == Instant(seconds: 1_700_000_000))
        #expect(TimestampLogic.parse("Tue, 14 Nov 2023 22:13:20 GMT")?.instant == Instant(seconds: 1_700_000_000))
    }
    @Test func parsesEverydayFormats() {
        #expect(TimestampLogic.parse("11/14/2023 22:13:20", zone: utc)?.instant == Instant(seconds: 1_700_000_000))
        #expect(TimestampLogic.parse("Nov 14, 2023", zone: utc)?.instant == Instant(seconds: 1_699_920_000))
        #expect(TimestampLogic.parse("2023/11/14 22:13", zone: utc)?.instant == Instant(seconds: 1_699_999_980))
    }
    @Test func instantRoundTripsThroughUnits() {
        let instant = Instant(seconds: 1_700_000_000, nanos: 123_456_789)
        #expect(instant.epoch(in: .seconds) == 1_700_000_000)
        #expect(instant.epoch(in: .milliseconds) == 1_700_000_000_123)
        #expect(instant.epoch(in: .microseconds) == 1_700_000_000_123_456)
        #expect(instant.epoch(in: .nanoseconds) == 1_700_000_000_123_456_789)
    }
    @Test func epochOverflowReturnsNil() {
        #expect(Instant(seconds: 253_402_300_799).epoch(in: .nanoseconds) == nil)
    }
    @Test func instantFromDateKeepsFraction() {
        let instant = Instant(Date(timeIntervalSince1970: 1_700_000_000.25))
        #expect(instant.seconds == 1_700_000_000)
        #expect(instant.nanos == 250_000_000)
        #expect(Instant(Date(timeIntervalSince1970: -0.5)) == Instant(seconds: -1, nanos: 500_000_000))
    }
    @Test func negativeUnitConstruction() {
        #expect(Instant(-1, unit: .milliseconds) == Instant(seconds: -1, nanos: 999_000_000))
        #expect(Instant(-1000, unit: .milliseconds) == Instant(seconds: -1, nanos: 0))
    }
    @Test func iso8601Output() {
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000)) == "2023-11-14T22:13:20Z")
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000, nanos: 120_000_000)) == "2023-11-14T22:13:20.120Z")
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000, nanos: 123_456_000)) == "2023-11-14T22:13:20.123456Z")
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000, nanos: 123_456_789)) == "2023-11-14T22:13:20.123456789Z")
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000), zone: tokyo) == "2023-11-15T07:13:20+09:00")
        let india = TimeZone(identifier: "Asia/Kolkata")!
        #expect(TimestampLogic.iso8601(Instant(seconds: 1_700_000_000), zone: india) == "2023-11-15T03:43:20+05:30")
    }
    @Test func rfc2822AndHTTPOutput() {
        #expect(TimestampLogic.rfc2822(Instant(seconds: 1_700_000_000)) == "Tue, 14 Nov 2023 22:13:20 +0000")
        #expect(TimestampLogic.httpDate(Instant(seconds: 1_700_000_000)) == "Tue, 14 Nov 2023 22:13:20 GMT")
    }
    @Test func readableOutputIncludesZone() {
        let text = TimestampLogic.readable(Instant(seconds: 1_700_000_000), zone: utc)
        #expect(text.hasPrefix("Tuesday, 14 November 2023 at 22:13:20"))
    }
    @Test func durationShowsTwoLargestUnits() {
        #expect(TimestampLogic.duration(0) == "0 s")
        #expect(TimestampLogic.duration(42) == "42 s")
        #expect(TimestampLogic.duration(310) == "5 min 10 s")
        #expect(TimestampLogic.duration(3 * 3600 + 5) == "3 h 5 s")
        #expect(TimestampLogic.duration(2 * 86_400 + 3 * 3600) == "2 d 3 h")
        #expect(TimestampLogic.duration(-90) == "1 min 30 s")
    }
    @Test func relativeWording() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(TimestampLogic.relative(Instant(now), now: now) == "now")
        #expect(TimestampLogic.relative(Instant(seconds: 1_000_000 - 90), now: now) == "1 min 30 s ago")
        #expect(TimestampLogic.relative(Instant(seconds: 1_000_000 + 7_200), now: now) == "in 2 h")
    }
}
