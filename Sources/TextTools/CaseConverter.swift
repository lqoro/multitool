import Foundation

enum TextCase: String, CaseIterable, Identifiable {
    case upper = "UPPERCASE"
    case lower = "lowercase"
    case title = "Title Case"
    case sentence = "Sentence case"
    case camel = "camelCase"
    case pascal = "PascalCase"
    case snake = "snake_case"
    case constant = "CONSTANT_CASE"
    case kebab = "kebab-case"
    case dot = "dot.case"
    case alternating = "aLtErNaTiNg"
    case inverse = "iNVERSE"

    var id: String { rawValue }
}

enum CaseConverter {
    static let smallWords: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "en", "for", "if", "in", "nor", "of", "on", "or", "per", "the", "to", "v", "vs", "via",
    ]

    static func convert(_ text: String, to style: TextCase) -> String {
        switch style {
        case .upper: text.uppercased()
        case .lower: text.lowercased()
        case .title: perLine(text, titleCase)
        case .sentence: sentenceCase(text)
        case .camel: identifier(text) { words in words.enumerated().map { $0.offset == 0 ? $0.element : capitalized($0.element) }.joined() }
        case .pascal: identifier(text) { $0.map(capitalized).joined() }
        case .snake: identifier(text) { $0.joined(separator: "_") }
        case .constant: identifier(text) { $0.joined(separator: "_").uppercased() }
        case .kebab: identifier(text) { $0.joined(separator: "-") }
        case .dot: identifier(text) { $0.joined(separator: ".") }
        case .alternating: alternating(text)
        case .inverse: text.map { $0.isUppercase ? $0.lowercased() : ($0.isLowercase ? $0.uppercased() : String($0)) }.joined()
        }
    }

    // MARK: Programming styles

    /// Lowercased words of an identifier or phrase. Splits at anything that is not a letter or digit,
    /// at lower-to-upper changes, at the end of an acronym (`HTTPResponse`) and between letters and digits.
    static func words(in text: String) -> [String] {
        let characters = Array(text.filter { $0 != "'" && $0 != "’" })
        var words: [String] = []
        var current = ""
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current) }
                current = ""
                continue
            }
            if let previous = current.last {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let lowerToUpper = previous.isLowercase && character.isUppercase
                let acronymEnd = previous.isUppercase && character.isUppercase && (next?.isLowercase ?? false)
                let letterDigit = (previous.isLetter && character.isNumber) || (previous.isNumber && character.isLetter)
                if lowerToUpper || acronymEnd || letterDigit {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.lowercased() }
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    private static func perLine(_ text: String, _ transform: (String) -> String) -> String {
        text.components(separatedBy: "\n").map(transform).joined(separator: "\n")
    }

    /// Converts each line on its own, keeping its indentation.
    private static func identifier(_ text: String, _ join: ([String]) -> String) -> String {
        perLine(text) { line in
            let indent = line.prefix(while: \.isWhitespace)
            return indent + join(words(in: String(line.dropFirst(indent.count))))
        }
    }

    // MARK: Prose styles

    /// True when a word carries its own capitals (iPhone, NASA, McDonald) that should be left alone.
    private static func hasOwnCapitals(_ word: String) -> Bool {
        guard let firstLetter = word.firstIndex(where: \.isLetter) else { return false }
        return word[word.index(after: firstLetter)...].contains(where: \.isUppercase)
    }

    private static func isAllCaps(_ text: String) -> Bool {
        text.contains(where: \.isUppercase) && !text.contains(where: \.isLowercase)
    }

    /// Uppercases the first letter, skipping opening quotes and brackets.
    private static func capitalizingFirstLetter(_ word: String) -> String {
        guard let index = word.firstIndex(where: \.isLetter) else { return word }
        return word[..<index] + word[index].uppercased() + word[word.index(after: index)...]
    }

    private static func titleCase(_ line: String) -> String {
        let source = isAllCaps(line) ? line.lowercased() : line
        let pieces = source.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let wordIndices = pieces.indices.filter { pieces[$0].contains(where: \.isLetter) }
        var forceNext = true
        var result = pieces
        for index in wordIndices {
            let isEdge = index == wordIndices.first || index == wordIndices.last
            let parts = pieces[index].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            result[index] = parts.enumerated().map { offset, part in
                if hasOwnCapitals(part) { return part }
                let bare = part.lowercased().trimmingCharacters(in: .punctuationCharacters)
                let keepSmall = smallWords.contains(bare) && !(offset == 0 && (isEdge || forceNext))
                return keepSmall ? part.lowercased() : capitalizingFirstLetter(part.lowercased())
            }.joined(separator: "-")
            forceNext = pieces[index].last.map { ":.!?".contains($0) } ?? false
        }
        return result.joined(separator: " ")
    }

    private static func sentenceCase(_ text: String) -> String {
        let source = isAllCaps(text) ? text.lowercased() : text
        var result = ""
        var word = ""
        var atSentenceStart = true
        func flush() {
            guard !word.isEmpty else { return }
            let bare = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
            var converted = hasOwnCapitals(word) ? word : word.lowercased()
            if bare == "i" || bare.hasPrefix("i'") || bare.hasPrefix("i’") { converted = capitalizingFirstLetter(converted) }
            if atSentenceStart && !hasOwnCapitals(word) { converted = capitalizingFirstLetter(converted) }
            if word.contains(where: { $0.isLetter || $0.isNumber }) {
                let end = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)]")).last
                atSentenceStart = end.map { ".!?".contains($0) } ?? false
            }
            result += converted
            word = ""
        }
        for character in source {
            if character.isWhitespace {
                flush()
                if character.isNewline { atSentenceStart = true }
                result.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        return result
    }

    /// Alternates over letters only, starting lowercase: "hello world" becomes "hElLo WoRlD".
    private static func alternating(_ text: String) -> String {
        var upper = false
        return text.map { character -> String in
            guard character.isLetter else { return String(character) }
            defer { upper.toggle() }
            return upper ? character.uppercased() : character.lowercased()
        }.joined()
    }
}
