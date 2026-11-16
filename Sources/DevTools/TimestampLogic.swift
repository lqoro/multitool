import Foundation

enum TimeUnit: String, CaseIterable, Identifiable {
    case seconds = "Seconds", milliseconds = "Milliseconds", microseconds = "Microseconds", nanoseconds = "Nanoseconds"
    var id: String { rawValue }
    var perSecond: Int64 {
        switch self {
        case .seconds: 1
        case .milliseconds: 1_000
        case .microseconds: 1_000_000
        case .nanoseconds: 1_000_000_000
        }
    }
}

/// A point in time kept as whole seconds plus nanoseconds, so sub-millisecond input is not rounded.
struct Instant: Equatable {
    let seconds: Int64
    /// Always 0..<1_000_000_000.
    let nanos: Int64

    init(seconds: Int64, nanos: Int64 = 0) {
        self.seconds = seconds
        self.nanos = nanos
    }

    init(_ date: Date) {
        let whole = date.timeIntervalSince1970.rounded(.down)
        seconds = Int64(whole)
        nanos = min(Int64(((date.timeIntervalSince1970 - whole) * 1_000_000_000).rounded()), 999_999_999)
    }

    /// `value` counted in `unit` since the Unix epoch. Negative values are before 1970.
    init(_ value: Int64, unit: TimeUnit) {
        let per = unit.perSecond
        let whole = value >= 0 ? value / per : -((-value + per - 1) / per)
        seconds = whole
        nanos = (value - whole * per) * (1_000_000_000 / per)
    }

    var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000) }

    /// The epoch value in `unit` (truncated), or nil if it does not fit in 64 bits.
    func epoch(in unit: TimeUnit) -> Int64? {
        let (scaled, overflow) = seconds.multipliedReportingOverflow(by: unit.perSecond)
        let (sum, overflow2) = scaled.addingReportingOverflow(nanos / (1_000_000_000 / unit.perSecond))
        return overflow || overflow2 ? nil : sum
    }
}

enum TimestampLogic {
    struct Parsed: Equatable {
        let instant: Instant
        /// Set when the input was a number.
        let unit: TimeUnit?
        /// True when a date had no time zone and was read as local time.
        let assumedLocal: Bool
    }

    /// Years 0001 to 9999; anything outside is treated as a typo.
    private static let validSeconds: ClosedRange<Int64> = -62_135_596_800...253_402_300_799

    /// 10 digits read as seconds, 13 as milliseconds, 16 as microseconds, 19 as nanoseconds.
    static func detectUnit(_ value: Int64) -> TimeUnit {
        switch value.magnitude {
        case ..<100_000_000_000: .seconds
        case ..<100_000_000_000_000: .milliseconds
        case ..<100_000_000_000_000_000: .microseconds
        default: .nanoseconds
        }
    }

    /// Reads a Unix timestamp (optionally with decimals) or a date. `unit` nil means detect.
    static func parse(_ text: String, unit: TimeUnit? = nil, zone: TimeZone = .current) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let number = parseNumber(trimmed, unit: unit) { return number }
        if let (instant, hadZone) = parseISO(trimmed, zone: zone) ?? parseOther(trimmed, zone: zone),
           validSeconds.contains(instant.seconds) {
            return Parsed(instant: instant, unit: nil, assumedLocal: !hadZone)
        }
        return nil
    }

    private static func parseNumber(_ text: String, unit: TimeUnit?) -> Parsed? {
        let cleaned = text.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: ",", with: "")
        let pieces = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count <= 2, let whole = Int64(pieces[0]), pieces[0].last?.isNumber == true else { return nil }
        let fraction = pieces.count == 2 ? String(pieces[1]) : ""
        guard fraction.allSatisfy({ $0.isASCII && $0.isNumber }), pieces.count == 1 || !fraction.isEmpty else { return nil }
        let chosen = unit ?? detectUnit(whole)
        var instant = Instant(whole, unit: chosen)
        if !fraction.isEmpty {
            // Decimals refine the value: 1700000000.5 seconds is half a second later.
            let digits = String((fraction + "000000000").prefix(9))
            let extra = (Int64(digits) ?? 0) / chosen.perSecond
            let negative = cleaned.hasPrefix("-")
            let total = instant.nanos + (negative ? -extra : extra)
            instant = Instant(seconds: instant.seconds + (total < 0 ? -1 : 0), nanos: (total + 1_000_000_000) % 1_000_000_000)
        }
        guard validSeconds.contains(instant.seconds) else { return nil }
        return Parsed(instant: instant, unit: chosen, assumedLocal: false)
    }

    private static let isoPattern = try? NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?$"#,
        options: [.caseInsensitive]
    )

    /// ISO 8601 with any number of fractional digits. Returns the instant and whether a zone was written.
    private static func parseISO(_ text: String, zone: TimeZone) -> (Instant, Bool)? {
        let source = text as NSString
        guard let match = isoPattern?.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        func number(_ index: Int) -> Int { group(index).flatMap { Int($0) } ?? 0 }

        var usedZone = zone
        if let written = group(8) {
            if written.uppercased() == "Z" {
                usedZone = TimeZone(secondsFromGMT: 0) ?? zone
            } else {
                let digits = written.dropFirst().replacingOccurrences(of: ":", with: "")
                let hours = Int(digits.prefix(2)) ?? 0, minutes = Int(digits.dropFirst(2)) ?? 0
                let offset = (hours * 3600 + minutes * 60) * (written.hasPrefix("-") ? -1 : 1)
                guard let fixed = TimeZone(secondsFromGMT: offset) else { return nil }
                usedZone = fixed
            }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = usedZone
        let components = DateComponents(year: number(1), month: number(2), day: number(3), hour: number(4), minute: number(5), second: number(6))
        guard (1...12).contains(number(2)), (1...31).contains(number(3)), number(4) < 24, number(5) < 60, number(6) < 61,
              let date = calendar.date(from: components) else { return nil }
        // The calendar rolls Feb 30 over to Mar 1; a date that doesn't exist is a typo, not a date.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == number(1), check.month == number(2), check.day == number(3) else { return nil }
        let nanos = group(7).map { Int64(String(($0 + "000000000").prefix(9))) ?? 0 } ?? 0
        return (Instant(seconds: Int64(date.timeIntervalSince1970.rounded(.down)), nanos: nanos), group(8) != nil)
    }

    /// RFC 2822, HTTP dates and a few everyday spellings.
    private static func parseOther(_ text: String, zone: TimeZone) -> (Instant, Bool)? {
        let formats: [(String, Bool)] = [
            ("EEE, d MMM yyyy HH:mm:ss Z", true), ("d MMM yyyy HH:mm:ss Z", true),
            ("EEE, d MMM yyyy HH:mm:ss zzz", true), ("EEE, d MMM yyyy HH:mm Z", true),
            ("EEE MMM d HH:mm:ss zzz yyyy", true), ("EEE MMM d HH:mm:ss yyyy", false),
            ("yyyy/MM/dd HH:mm:ss", false), ("yyyy/MM/dd HH:mm", false), ("yyyy/MM/dd", false),
            ("MM/dd/yyyy HH:mm:ss", false), ("MM/dd/yyyy HH:mm", false), ("MM/dd/yyyy", false),
            ("d MMM yyyy HH:mm:ss", false), ("d MMM yyyy HH:mm", false), ("d MMM yyyy", false),
            ("MMM d, yyyy HH:mm:ss", false), ("MMM d, yyyy h:mm a", false), ("MMM d, yyyy", false),
            ("MMMM d, yyyy", false),
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.isLenient = false
        for (format, hasZone) in formats {
            formatter.dateFormat = format
            guard let date = formatter.date(from: text) else { continue }
            // DateFormatter accepts any punctuation for "/" ("1.2.3" reads as a date), so the separators must match.
            if !hasZone, separators(of: formatter.string(from: date)) != separators(of: text) { continue }
            return (Instant(date), hasZone)
        }
        return nil
    }

    private static func separators(of text: String) -> String {
        String(text.filter { !$0.isLetter && !$0.isNumber })
    }

    // MARK: Formatting

    private static func formatter(_ format: String, zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }

    static let utc = TimeZone(secondsFromGMT: 0) ?? .gmt

    /// `2024-05-01T12:00:00Z`, with 3, 6 or 9 fractional digits when the instant has them.
    static func iso8601(_ instant: Instant, zone: TimeZone = utc) -> String {
        var fraction = ""
        if instant.nanos != 0 {
            let digits = String(format: "%09lld", instant.nanos)
            fraction = "." + (instant.nanos % 1_000_000 == 0 ? digits.prefix(3) : instant.nanos % 1_000 == 0 ? digits.prefix(6) : digits.prefix(9))
        }
        let whole = Date(timeIntervalSince1970: Double(instant.seconds))
        let offset = zone.secondsFromGMT(for: whole)
        let suffix = offset == 0 ? "Z" : String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset) / 60 % 60)
        return formatter("yyyy-MM-dd'T'HH:mm:ss", zone: zone).string(from: whole) + fraction + suffix
    }

    static func rfc2822(_ instant: Instant, zone: TimeZone = utc) -> String {
        formatter("EEE, dd MMM yyyy HH:mm:ss Z", zone: zone).string(from: Date(timeIntervalSince1970: Double(instant.seconds)))
    }

    static func httpDate(_ instant: Instant) -> String {
        formatter("EEE, dd MMM yyyy HH:mm:ss 'GMT'", zone: utc).string(from: Date(timeIntervalSince1970: Double(instant.seconds)))
    }

    /// `Wednesday, 1 May 2024 at 14:00:00 CEST`.
    static func readable(_ instant: Instant, zone: TimeZone) -> String {
        formatter("EEEE, d MMMM yyyy 'at' HH:mm:ss zzz", zone: zone).string(from: Date(timeIntervalSince1970: Double(instant.seconds)))
    }

    /// The two largest units of a length of time: `2 d 3 h`, `5 min 10 s`, `42 s`.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int64(abs(seconds).rounded())
        let units: [(String, Int64)] = [("y", 31_557_600), ("d", 86_400), ("h", 3_600), ("min", 60), ("s", 1)]
        var parts: [String] = []
        var rest = total
        for (name, size) in units where parts.count < 2 {
            let count = rest / size
            if count > 0 || (!parts.isEmpty && size > 1) || (parts.isEmpty && size == 1) {
                if count > 0 || parts.isEmpty { parts.append("\(count) \(name)") }
                rest -= count * size
            }
        }
        return parts.joined(separator: " ")
    }

    static func relative(_ instant: Instant, now: Date = Date()) -> String {
        let delta = instant.date.timeIntervalSince(now)
        if abs(delta) < 1 { return "now" }
        return delta < 0 ? "\(duration(delta)) ago" : "in \(duration(delta))"
    }
}
