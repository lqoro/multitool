import AppKit

/// Plain text is translated line by line so blank lines, indentation and list layout survive.
enum PlainTranslation {
    struct Line: Equatable {
        var indent: String
        var body: String
        var needsTranslation: Bool { body.contains(where: \.isLetter) }
    }

    static func lines(_ text: String) -> [Line] {
        text.components(separatedBy: "\n").map { line in
            let indent = String(line.prefix(while: \.isWhitespace))
            return Line(indent: indent, body: String(line.dropFirst(indent.count)))
        }
    }

    static func units(_ lines: [Line]) -> [String] {
        lines.filter(\.needsTranslation).map(\.body)
    }

    static func rebuild(_ lines: [Line], translations: [String]) -> String {
        var remaining = translations[...]
        return lines.map { line in
            guard line.needsTranslation, let translated = remaining.popFirst() else { return line.indent + line.body }
            return line.indent + translated
        }.joined(separator: "\n")
    }
}

/// Formatted documents are translated in pieces so their styling can be put back. A paragraph with
/// one style is one piece; a paragraph that mixes styles (a bold word, a link) is one piece per style run.
enum RichTranslation {
    struct Piece: Equatable {
        var range: NSRange
        var text: String
    }

    static func pieces(in document: NSAttributedString) -> [Piece] {
        let string = document.string as NSString
        var pieces: [Piece] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byParagraphs, .substringNotRequired]) { _, paragraph, _, _ in
            guard paragraph.length > 0 else { return }
            var runs: [NSRange] = []
            document.enumerateAttributes(in: paragraph) { _, run, _ in runs.append(run) }
            for range in runs.count == 1 ? [paragraph] : runs {
                if let piece = piece(string, range) { pieces.append(piece) }
            }
        }
        return pieces
    }

    /// The range without its surrounding whitespace, when it has letters to translate.
    private static func piece(_ string: NSString, _ range: NSRange) -> Piece? {
        let text = string.substring(with: range)
        guard text.contains(where: \.isLetter) else { return nil }
        let leading = text.prefix(while: \.isWhitespace).utf16.count
        let trailing = text.reversed().prefix(while: \.isWhitespace).reduce(0) { $0 + String($1).utf16.count }
        let core = NSRange(location: range.location + leading, length: range.length - leading - trailing)
        return Piece(range: core, text: string.substring(with: core))
    }

    /// The document with each piece replaced. A replacement takes the style of the text it replaces.
    static func applying(_ translations: [String], to pieces: [Piece], in document: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: document)
        for (piece, translation) in zip(pieces, translations).reversed() {
            result.replaceCharacters(in: piece.range, with: translation)
        }
        return result
    }
}
