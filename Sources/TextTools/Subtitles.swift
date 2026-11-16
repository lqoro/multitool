import Foundation

/// One stretch of speech with its time range, in seconds.
struct TranscriptSegment: Equatable {
    var start: Double
    var end: Double
    var text: String
}

/// A recognised word (or token). `text` keeps whatever spacing the recogniser produced.
struct TimedWord: Equatable {
    var text: String
    var start: Double
    var end: Double
}

struct SubtitleCue: Equatable {
    var index: Int?
    var start: Double
    var end: Double
    var text: String
}

enum Timestamp {
    private static func parts(_ seconds: Double) -> (h: Int, m: Int, s: Int, ms: Int) {
        let total = Int((max(seconds, 0) * 1000).rounded())
        return (total / 3_600_000, total / 60_000 % 60, total / 1000 % 60, total % 1000)
    }

    /// `00:01:02,345`
    static func srt(_ seconds: Double) -> String {
        let p = parts(seconds)
        return String(format: "%02d:%02d:%02d,%03d", p.h, p.m, p.s, p.ms)
    }

    /// `1:02` or `1:02:03`, for reading.
    static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Reads `HH:MM:SS,mmm`, `HH:MM:SS.mmm`, `MM:SS.mmm` and `SS`.
    static func parse(_ text: String) -> Double? {
        let fields = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var seconds = 0.0
        for field in fields {
            guard let value = Double(field), value >= 0 else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }
}

enum Transcript {
    private static let sentenceEnders: Set<Character> = [".", "?", "!", "。", "？", "！", "…"]

    /// Groups words into subtitle-sized segments: a new one starts after a sentence end, after a pause
    /// longer than `maxGap`, or when the line would pass `maxCharacters`.
    static func group(_ words: [TimedWord], maxCharacters: Int = 84, maxGap: Double = 0.8) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var current: TranscriptSegment?
        func close() {
            guard var segment = current else { return }
            segment.text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !segment.text.isEmpty { segments.append(segment) }
            current = nil
        }
        for word in words {
            if let open = current {
                let trimmed = open.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let endsSentence = trimmed.last.map(sentenceEnders.contains) ?? false
                let startsNewWord = word.text.first?.isWhitespace ?? false
                let tooLong = trimmed.count + word.text.count > maxCharacters
                if word.start - open.end > maxGap || (endsSentence && startsNewWord) || (tooLong && startsNewWord) { close() }
            }
            if var open = current {
                open.text += word.text
                open.end = max(open.end, word.end)
                current = open
            } else {
                current = TranscriptSegment(start: word.start, end: word.end, text: word.text)
            }
        }
        close()
        return segments
    }

    static func plainText(_ segments: [TranscriptSegment]) -> String {
        segments.map(\.text).joined(separator: " ")
    }

    static func timestampedText(_ segments: [TranscriptSegment]) -> String {
        segments.map { "[\(Timestamp.clock($0.start))] \($0.text)" }.joined(separator: "\n")
    }

    static func srt(_ segments: [TranscriptSegment]) -> String {
        SRT.format(segments.enumerated().map { SubtitleCue(index: $0.offset + 1, start: $0.element.start, end: $0.element.end, text: $0.element.text) })
    }
}

enum SRT {
    /// Cues are renumbered from 1. An end before the start is pushed to the start.
    static func format(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { offset, cue in
            "\(offset + 1)\n\(Timestamp.srt(cue.start)) --> \(Timestamp.srt(max(cue.end, cue.start)))\n\(cue.text)\n"
        }.joined(separator: "\n")
    }

    /// Reads SRT and the cue part of WebVTT. Blocks without a valid timing line are skipped.
    static func parse(_ text: String) -> [SubtitleCue] {
        let layout = SubtitleText.layout(text)
        return layout.textBlocks.compactMap { block in
            let timing = layout.lines[block.lowerBound - 1].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = Timestamp.parse(timing[0]),
                  let end = Timestamp.parse(timing[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0])
            else { return nil }
            let index = block.lowerBound >= 2 ? Int(layout.lines[block.lowerBound - 2].trimmingCharacters(in: .whitespaces)) : nil
            return SubtitleCue(index: index, start: start, end: end, text: layout.lines[block].joined(separator: "\n"))
        }
    }

    /// Just the words of a subtitle file, tags removed, one cue per line.
    static func spokenText(_ text: String) -> String {
        parse(text).map { cue in
            SubtitleText.tokens(cue.text.replacingOccurrences(of: "\n", with: " ")).compactMap { token -> String? in
                if case .text(let value) = token { return value } else { return nil }
            }.joined().trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A subtitle file split into lines, with the line ranges that hold cue text. Everything outside
/// those ranges (numbers, timings, headers, notes, styles) is carried through untouched.
struct SubtitleLayout: Equatable {
    var lines: [String]
    var textBlocks: [Range<Int>]
    var lineEnding: String
    var hasBOM: Bool

    var text: String { (hasBOM ? "\u{FEFF}" : "") + lines.joined(separator: lineEnding) }
}

enum SubtitleText {
    enum Token: Equatable {
        case tag(String)
        case text(String)
    }

    static func layout(_ text: String) -> SubtitleLayout {
        let hasBOM = text.hasPrefix("\u{FEFF}")
        let body = hasBOM ? String(text.dropFirst()) : text
        let lineEnding = body.contains("\r\n") ? "\r\n" : "\n"
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var blocks: [Range<Int>] = []
        var index = 0
        while index < lines.count {
            defer { index += 1 }
            guard lines[index].contains("-->") else { continue }
            var end = index + 1
            while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).isEmpty, !lines[end].contains("-->") { end += 1 }
            if end > index + 1 { blocks.append(index + 1..<end) }
            index = end - 1
        }
        return SubtitleLayout(lines: lines, textBlocks: blocks, lineEnding: lineEnding, hasBOM: hasBOM)
    }

    /// Splits a line into styling tags (`<i>`, `<c.red>`, `{\an8}`) and the text between them.
    static func tokens(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var text = ""
        var rest = Substring(line)
        func flush() {
            if !text.isEmpty { tokens.append(.text(text)) }
            text = ""
        }
        while let first = rest.first {
            let closer: Character? = first == "<" ? ">" : (rest.hasPrefix("{\\") ? "}" : nil)
            if let closer, let close = rest.firstIndex(of: closer) {
                flush()
                tokens.append(.tag(String(rest[...close])))
                rest = rest[rest.index(after: close)...]
            } else {
                text.append(first)
                rest = rest.dropFirst()
            }
        }
        flush()
        return tokens
    }

    private static func hasLetters(_ text: String) -> Bool { text.contains(where: \.isLetter) }

    private static func isTagged(_ block: [String]) -> Bool {
        block.contains { line in tokens(line).contains { if case .tag = $0 { true } else { false } } }
    }

    /// The strings of one cue that need translating, in the order `rebuild` expects them back.
    /// A plain cue is one unit (its lines joined); a cue with tags is one unit per piece of text.
    static func units(for block: [String]) -> [String] {
        if isTagged(block) {
            return block.flatMap { line in
                tokens(line).compactMap { token -> String? in
                    if case .text(let value) = token, hasLetters(value) { return value.trimmingCharacters(in: .whitespaces) }
                    return nil
                }
            }
        }
        let joined = block.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        return hasLetters(joined) ? [joined] : []
    }

    /// Puts translations back into a cue, keeping its tags and its number of lines.
    static func rebuild(block: [String], translations: [String]) -> [String] {
        var remaining = translations[...]
        if isTagged(block) {
            return block.map { line in
                tokens(line).map { token -> String in
                    switch token {
                    case .tag(let tag):
                        return tag
                    case .text(let value):
                        guard hasLetters(value), let translated = remaining.popFirst() else { return value }
                        let leading = value.prefix(while: \.isWhitespace), trailing = value.reversed().prefix(while: \.isWhitespace).reversed()
                        return leading + translated + String(trailing)
                    }
                }.joined()
            }
        }
        guard let translated = remaining.popFirst() else { return block }
        return rewrap(translated, lineCount: block.count)
    }

    /// Breaks `text` into at most `lineCount` lines of similar length.
    static func rewrap(_ text: String, lineCount: Int) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard lineCount > 1, words.count > 1 else { return [words.joined(separator: " ")] }
        let target = Double(words.reduce(0) { $0 + $1.count } + words.count - 1) / Double(lineCount)
        var lines: [String] = []
        var current = ""
        for word in words {
            let candidate = current.isEmpty ? word : current + " " + word
            let overshoots = Double(candidate.count) - target > target - Double(current.count)
            if !current.isEmpty, lines.count < lineCount - 1, overshoots {
                lines.append(current)
                current = word
            } else {
                current = candidate
            }
        }
        lines.append(current)
        return lines
    }

    /// Every unit of the whole file, in order.
    static func units(in layout: SubtitleLayout) -> [String] {
        layout.textBlocks.flatMap { units(for: Array(layout.lines[$0])) }
    }

    /// The file with its cue text replaced by `translations` (one per unit from `units(in:)`).
    static func applying(_ translations: [String], to layout: SubtitleLayout) -> SubtitleLayout {
        var result = layout
        var lines: [String] = []
        var blocks: [Range<Int>] = []
        var cursor = 0, used = 0
        for block in layout.textBlocks {
            lines.append(contentsOf: layout.lines[cursor..<block.lowerBound])
            let original = Array(layout.lines[block])
            let count = units(for: original).count
            let rebuilt = rebuild(block: original, translations: Array(translations[used..<min(used + count, translations.count)]))
            used += count
            blocks.append(lines.count..<lines.count + rebuilt.count)
            lines.append(contentsOf: rebuilt)
            cursor = block.upperBound
        }
        lines.append(contentsOf: layout.lines[cursor...])
        result.lines = lines
        result.textBlocks = blocks
        return result
    }
}
