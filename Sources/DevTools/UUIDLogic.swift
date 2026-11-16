import Foundation

enum UUIDVersion: String, CaseIterable, Identifiable {
    case v4 = "v4 (random)", v7 = "v7 (time-ordered)"
    var id: String { rawValue }
}

enum UUIDLogic {
    static let maxCount = 10_000

    struct Inspection: Equatable {
        let canonical: String
        /// Nil when the variant is not the RFC one, so the version bits mean nothing.
        let version: Int?
        let versionName: String
        let variant: String
        /// Only versions 1, 6 and 7 carry a time.
        let timestamp: Date?
    }

    // MARK: Generating

    static func v4<G: RandomNumberGenerator>(using generator: inout G) -> [UInt8] {
        var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes
    }

    /// RFC 9562 version 7: 48-bit Unix milliseconds, 12 bits `randA`, 62 bits `randB`.
    static func v7(milliseconds: UInt64, randA: UInt16, randB: UInt64) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in 0..<6 { bytes[index] = UInt8((milliseconds >> UInt64(8 * (5 - index))) & 0xFF) }
        bytes[6] = 0x70 | UInt8((randA >> 8) & 0x0F)
        bytes[7] = UInt8(randA & 0xFF)
        for index in 0..<8 { bytes[8 + index] = UInt8((randB >> UInt64(8 * (7 - index))) & 0xFF) }
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes
    }

    /// Makes v7 UUIDs that keep sorting in creation order even within one millisecond,
    /// by using the 12 `randA` bits as a counter.
    struct V7Sequence {
        private var lastMilliseconds: UInt64 = 0
        private var counter: UInt16 = 0

        mutating func next<G: RandomNumberGenerator>(milliseconds now: UInt64, using generator: inout G) -> [UInt8] {
            if now > lastMilliseconds {
                lastMilliseconds = now
                counter = UInt16.random(in: 0..<0x800, using: &generator)
            } else if counter < 0xFFF {
                counter += 1
            } else {
                lastMilliseconds += 1
                counter = 0
            }
            return v7(milliseconds: lastMilliseconds, randA: counter, randB: UInt64.random(in: .min ... .max, using: &generator))
        }
    }

    static func format(_ bytes: [UInt8], uppercase: Bool = false, hyphens: Bool = true) -> String {
        var text = ""
        for (index, byte) in bytes.enumerated() {
            if hyphens, [4, 6, 8, 10].contains(index) { text += "-" }
            text += String(format: uppercase ? "%02X" : "%02x", byte)
        }
        return text
    }

    static func generate(_ version: UUIDVersion, count: Int, uppercase: Bool, hyphens: Bool, now: Date = Date()) -> [String] {
        var generator = SystemRandomNumberGenerator()
        var sequence = V7Sequence()
        let milliseconds = UInt64(max(now.timeIntervalSince1970, 0) * 1000)
        return (0..<min(max(count, 1), maxCount)).map { _ in
            let bytes = version == .v4 ? v4(using: &generator) : sequence.next(milliseconds: milliseconds, using: &generator)
            return format(bytes, uppercase: uppercase, hyphens: hyphens)
        }
    }

    // MARK: Inspecting

    /// Accepts any case, with or without hyphens, braces or a `urn:uuid:` prefix.
    static func parse(_ text: String) -> [UInt8]? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasPrefix("urn:uuid:") { cleaned.removeFirst(9) }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "{}()\"'"))
        if cleaned.contains("-") {
            guard cleaned.split(separator: "-", omittingEmptySubsequences: false).map(\.count) == [8, 4, 4, 4, 12] else { return nil }
            cleaned.removeAll { $0 == "-" }
        }
        guard cleaned.count == 32, cleaned.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let digits = Array(cleaned)
        return (0..<16).compactMap { UInt8(String(digits[($0 * 2)..<($0 * 2 + 2)]), radix: 16) }
    }

    static func inspect(_ text: String) -> Inspection? {
        guard let bytes = parse(text) else { return nil }
        let canonical = format(bytes)
        if bytes.allSatisfy({ $0 == 0 }) {
            return Inspection(canonical: canonical, version: nil, versionName: "Nil UUID (all zeros)", variant: "None", timestamp: nil)
        }
        if bytes.allSatisfy({ $0 == 0xFF }) {
            return Inspection(canonical: canonical, version: nil, versionName: "Max UUID (all ones)", variant: "None", timestamp: nil)
        }
        let variant: String
        switch bytes[8] >> 4 {
        case 0x0...0x7: variant = "NCS (legacy)"
        case 0x8...0xB: variant = "RFC 9562 / RFC 4122"
        case 0xC...0xD: variant = "Microsoft (legacy GUID)"
        default: variant = "Reserved"
        }
        guard (0x8...0xB).contains(bytes[8] >> 4) else {
            return Inspection(canonical: canonical, version: nil, versionName: "Not defined for this variant", variant: variant, timestamp: nil)
        }
        let version = Int(bytes[6] >> 4)
        let names = [
            1: "Version 1 (time and node)", 2: "Version 2 (DCE security)", 3: "Version 3 (name, MD5)",
            4: "Version 4 (random)", 5: "Version 5 (name, SHA-1)", 6: "Version 6 (reordered time)",
            7: "Version 7 (Unix time, sortable)", 8: "Version 8 (custom)",
        ]
        return Inspection(
            canonical: canonical, version: version, versionName: names[version] ?? "Version \(version) (unknown)",
            variant: variant, timestamp: timestamp(of: bytes, version: version)
        )
    }

    private static func timestamp(of bytes: [UInt8], version: Int) -> Date? {
        func value(_ range: Range<Int>) -> UInt64 { bytes[range].reduce(0) { ($0 << 8) | UInt64($1) } }
        /// 100 ns ticks between the Gregorian epoch (1582-10-15) and the Unix epoch.
        let gregorianOffset: UInt64 = 0x01B2_1DD2_1381_4000
        func gregorian(_ ticks: UInt64) -> Date {
            Date(timeIntervalSince1970: (Double(ticks) - Double(gregorianOffset)) / 10_000_000)
        }
        switch version {
        case 1:
            let low = value(0..<4), mid = value(4..<6), high = value(6..<8) & 0x0FFF
            return gregorian((high << 48) | (mid << 32) | low)
        case 6:
            let high = value(0..<4), mid = value(4..<6), low = value(6..<8) & 0x0FFF
            return gregorian((high << 28) | (mid << 12) | low)
        case 7:
            return Date(timeIntervalSince1970: Double(value(0..<6)) / 1000)
        default:
            return nil
        }
    }
}
