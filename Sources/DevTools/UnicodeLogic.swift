import Foundation

struct UnicodeEntry: Identifiable, Equatable {
    enum Problem: Equatable {
        case zeroWidth
        case oddSpace
        case control
        case lookalike(imitates: String)

        var label: String {
            switch self {
            case .zeroWidth: "Invisible"
            case .oddSpace: "Unusual space"
            case .control: "Control character"
            case .lookalike(let letter): "Looks like “\(letter)”"
            }
        }
    }

    let id: Int
    let scalar: Unicode.Scalar
    /// UTF-16 range in the inspected text, for highlighting.
    let range: NSRange
    let name: String
    let category: String
    let bytes: String
    let problem: Problem?
    var codePoint: String { UnicodeLogic.codePoint(scalar) }
    /// What to show for the character itself: hidden ones get a visible stand-in.
    var display: String { UnicodeLogic.display(scalar) }
}

enum UnicodeLogic {
    static let maxEntries = 5_000

    private static let zeroWidth: Set<UInt32> = [
        0x00AD, 0x034F, 0x061C, 0x115F, 0x1160, 0x180E, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F,
        0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2060, 0x2061, 0x2062, 0x2063, 0x2064,
        0x2066, 0x2067, 0x2068, 0x2069, 0x3164, 0xFEFF, 0xFFA0,
    ]

    /// Letters from other alphabets that are drawn like a Latin letter.
    static let lookalikes: [UInt32: String] = [
        // Cyrillic
        0x0430: "a", 0x0435: "e", 0x043E: "o", 0x0440: "p", 0x0441: "c", 0x0443: "y", 0x0445: "x", 0x0455: "s",
        0x0456: "i", 0x0458: "j", 0x04BB: "h", 0x0501: "d", 0x051B: "q", 0x051D: "w",
        0x0410: "A", 0x0412: "B", 0x0415: "E", 0x041A: "K", 0x041C: "M", 0x041D: "H", 0x041E: "O", 0x0420: "P",
        0x0421: "C", 0x0422: "T", 0x0425: "X", 0x0405: "S", 0x0406: "I", 0x0408: "J", 0x0423: "Y",
        // Greek
        0x03BF: "o", 0x03BD: "v", 0x03C1: "p", 0x03B9: "i",
        0x0391: "A", 0x0392: "B", 0x0395: "E", 0x0396: "Z", 0x0397: "H", 0x0399: "I", 0x039A: "K", 0x039C: "M",
        0x039D: "N", 0x039F: "O", 0x03A1: "P", 0x03A4: "T", 0x03A5: "Y", 0x03A7: "X",
        // Armenian, Latin extensions, fullwidth
        0x0585: "o", 0x0570: "h", 0x0578: "n", 0x057C: "n", 0x0261: "g", 0x0251: "a", 0x026A: "i", 0x1D00: "A",
        0x2170: "i", 0x2160: "I", 0x217C: "l", 0x2113: "l",
        0xFF21: "A", 0xFF41: "a", 0xFF4F: "o", 0xFF10: "0", 0xFF11: "1",
    ]

    static func codePoint(_ scalar: Unicode.Scalar) -> String {
        "U+" + String(format: scalar.value > 0xFFFF ? "%06X" : "%04X", scalar.value)
    }

    static func display(_ scalar: Unicode.Scalar) -> String {
        switch scalar.value {
        case 0x20: return "␠"
        case 0x09: return "⇥"
        case 0x0A: return "⏎"
        case 0x0D: return "↵"
        case 0..<0x20: return String(Unicode.Scalar(0x2400 + scalar.value) ?? "?")
        case 0x7F: return "␡"
        default:
            if scalar.properties.generalCategory == .format || scalar.properties.generalCategory == .spaceSeparator
                || scalar.properties.generalCategory == .control || zeroWidth.contains(scalar.value) {
                return "·"
            }
            return String(scalar)
        }
    }

    private static let controlNames = [
        "NULL", "START OF HEADING", "START OF TEXT", "END OF TEXT", "END OF TRANSMISSION", "ENQUIRY", "ACKNOWLEDGE", "BELL",
        "BACKSPACE", "CHARACTER TABULATION", "LINE FEED", "LINE TABULATION", "FORM FEED", "CARRIAGE RETURN", "SHIFT OUT", "SHIFT IN",
        "DATA LINK ESCAPE", "DEVICE CONTROL ONE", "DEVICE CONTROL TWO", "DEVICE CONTROL THREE", "DEVICE CONTROL FOUR",
        "NEGATIVE ACKNOWLEDGE", "SYNCHRONOUS IDLE", "END OF TRANSMISSION BLOCK", "CANCEL", "END OF MEDIUM", "SUBSTITUTE",
        "ESCAPE", "INFORMATION SEPARATOR FOUR", "INFORMATION SEPARATOR THREE", "INFORMATION SEPARATOR TWO", "INFORMATION SEPARATOR ONE",
    ]

    static func name(_ scalar: Unicode.Scalar) -> String {
        if let name = scalar.properties.name { return name }
        if let alias = scalar.properties.nameAlias { return alias }
        // The standard gives control characters no name of their own; use their traditional ones.
        if scalar.value < 0x20 { return controlNames[Int(scalar.value)] }
        if scalar.value == 0x7F { return "DELETE" }
        if (0x80..<0xA0).contains(scalar.value) { return "CONTROL \(codePoint(scalar))" }
        return "Unnamed character"
    }

    static func categoryName(_ category: Unicode.GeneralCategory) -> String {
        switch category {
        case .uppercaseLetter: "Letter, uppercase (Lu)"
        case .lowercaseLetter: "Letter, lowercase (Ll)"
        case .titlecaseLetter: "Letter, titlecase (Lt)"
        case .modifierLetter: "Letter, modifier (Lm)"
        case .otherLetter: "Letter, other (Lo)"
        case .nonspacingMark: "Mark, nonspacing (Mn)"
        case .spacingMark: "Mark, spacing (Mc)"
        case .enclosingMark: "Mark, enclosing (Me)"
        case .decimalNumber: "Number, decimal digit (Nd)"
        case .letterNumber: "Number, letter (Nl)"
        case .otherNumber: "Number, other (No)"
        case .connectorPunctuation: "Punctuation, connector (Pc)"
        case .dashPunctuation: "Punctuation, dash (Pd)"
        case .openPunctuation: "Punctuation, open (Ps)"
        case .closePunctuation: "Punctuation, close (Pe)"
        case .initialPunctuation: "Punctuation, initial quote (Pi)"
        case .finalPunctuation: "Punctuation, final quote (Pf)"
        case .otherPunctuation: "Punctuation, other (Po)"
        case .mathSymbol: "Symbol, math (Sm)"
        case .currencySymbol: "Symbol, currency (Sc)"
        case .modifierSymbol: "Symbol, modifier (Sk)"
        case .otherSymbol: "Symbol, other (So)"
        case .spaceSeparator: "Separator, space (Zs)"
        case .lineSeparator: "Separator, line (Zl)"
        case .paragraphSeparator: "Separator, paragraph (Zp)"
        case .control: "Other, control (Cc)"
        case .format: "Other, format (Cf)"
        case .surrogate: "Other, surrogate (Cs)"
        case .privateUse: "Other, private use (Co)"
        case .unassigned: "Other, unassigned (Cn)"
        @unknown default: "Unknown"
        }
    }

    static func utf8Bytes(_ scalar: Unicode.Scalar) -> String {
        String(scalar).utf8.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func problem(for scalar: Unicode.Scalar, previous: Unicode.Scalar?) -> UnicodeEntry.Problem? {
        let value = scalar.value
        // A joiner inside an emoji sequence (family, flag with skin tone…) is meant to be there.
        if value == 0x200D, let previous, previous.properties.isEmoji, previous.value > 0x7F || previous.value == 0xFE0F { return nil }
        if value == 0x200D, let previous, previous.value == 0xFE0F { return nil }
        if zeroWidth.contains(value) { return .zeroWidth }
        let category = scalar.properties.generalCategory
        if category == .spaceSeparator && value != 0x20 { return .oddSpace }
        if category == .lineSeparator || category == .paragraphSeparator { return .oddSpace }
        if category == .control && ![0x09, 0x0A, 0x0D].contains(value) { return .control }
        if let letter = lookalikes[value] { return .lookalike(imitates: letter) }
        return nil
    }

    /// One entry per Unicode scalar, up to `maxEntries`. The second value is true when the text was longer.
    static func inspect(_ text: String) -> (entries: [UnicodeEntry], truncated: Bool) {
        var entries: [UnicodeEntry] = []
        var location = 0
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            let length = scalar.value > 0xFFFF ? 2 : 1
            if entries.count >= maxEntries { return (entries, true) }
            entries.append(UnicodeEntry(
                id: entries.count, scalar: scalar, range: NSRange(location: location, length: length),
                name: name(scalar), category: categoryName(scalar.properties.generalCategory),
                bytes: utf8Bytes(scalar), problem: problem(for: scalar, previous: previous)
            ))
            location += length
            previous = scalar
        }
        return (entries, false)
    }

    enum CleanMode { case hidden, hiddenAndLookalikes }

    /// Removes invisible and control characters, turns unusual spaces into plain ones and, optionally,
    /// swaps look-alike letters for the Latin letters they imitate.
    static func cleanUp(_ text: String, mode: CleanMode) -> String {
        var out = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            defer { previous = scalar }
            switch problem(for: scalar, previous: previous) {
            case .zeroWidth, .control: continue
            case .oddSpace: out.append(" ")
            case .lookalike(let letter): if mode == .hiddenAndLookalikes, let latin = letter.unicodeScalars.first { out.append(latin) } else { out.append(scalar) }
            case nil: out.append(scalar)
            }
        }
        return String(out)
    }
}
