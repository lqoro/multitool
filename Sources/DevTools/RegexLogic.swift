import Foundation

struct RegexFlags: Equatable {
    var ignoreCase = false
    var multiline = false
    var dotMatchesNewline = false
    var extended = false

    var options: NSRegularExpression.Options {
        var result: NSRegularExpression.Options = []
        if ignoreCase { result.insert(.caseInsensitive) }
        if multiline { result.insert(.anchorsMatchLines) }
        if dotMatchesNewline { result.insert(.dotMatchesLineSeparators) }
        if extended { result.insert(.allowCommentsAndWhitespace) }
        return result
    }
}

struct RegexGroup: Equatable, Identifiable {
    let number: Int
    let name: String?
    /// Nil when the group did not take part in the match.
    let text: String?
    let range: NSRange?
    var id: Int { number }
}

struct RegexMatch: Equatable, Identifiable {
    let index: Int
    /// UTF-16 range in the searched text.
    let range: NSRange
    let text: String
    let groups: [RegexGroup]
    var id: Int { index }
}

struct RegexOutcome: Equatable {
    var matches: [RegexMatch] = []
    var totalMatches = 0
    var timedOut = false
    /// Why the pattern could not be used. Nil when it compiled.
    var patternError: String?
    /// The text with every match replaced. Nil when no replacement was asked for.
    var replaced: String?
}

enum RegexLogic {
    static let timeLimit: TimeInterval = 2
    static let matchLimit = 5_000

    /// Compiles and runs the pattern. A runaway pattern is stopped after `timeLimit` seconds (or when the
    /// calling task is cancelled) and the matches found so far are returned with `timedOut` set.
    static func run(pattern: String, flags: RegexFlags, text: String, replacement: String? = nil, timeLimit: TimeInterval = timeLimit) -> RegexOutcome {
        guard !pattern.isEmpty else { return RegexOutcome() }
        let expression: NSRegularExpression
        do {
            expression = try NSRegularExpression(pattern: pattern, options: flags.options)
        } catch {
            return RegexOutcome(patternError: explain(pattern))
        }
        let names = groupNames(in: pattern)
        let source = text as NSString
        let deadline = Date().addingTimeInterval(timeLimit)
        var outcome = RegexOutcome()
        var results: [NSTextCheckingResult] = []
        expression.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(location: 0, length: source.length)) { result, matchFlags, stop in
            if Task.isCancelled || Date() > deadline {
                outcome.timedOut = !Task.isCancelled
                stop.pointee = true
                return
            }
            guard matchFlags.contains(.progress) == false, let result else { return }
            outcome.totalMatches += 1
            if results.count < matchLimit { results.append(result) }
        }
        outcome.matches = results.enumerated().map { index, result in
            RegexMatch(index: index + 1, range: result.range, text: source.substring(with: result.range), groups: groups(of: result, in: source, names: names))
        }
        if let replacement {
            outcome.replaced = replace(in: source, results: results, template: replacement, names: names)
        }
        return outcome
    }

    private static func groups(of result: NSTextCheckingResult, in source: NSString, names: [Int: String]) -> [RegexGroup] {
        guard result.numberOfRanges > 1 else { return [] }
        return (1..<result.numberOfRanges).map { number in
            let range = result.range(at: number)
            let found = range.location != NSNotFound
            return RegexGroup(number: number, name: names[number], text: found ? source.substring(with: range) : nil, range: found ? range : nil)
        }
    }

    // MARK: Group names

    /// Numbers every capturing group like the regex engine does and records the names of `(?<name>…)` groups.
    static func groupNames(in pattern: String) -> [Int: String] {
        let characters = Array(pattern)
        var names: [Int: String] = [:]
        var number = 0
        var index = 0
        var inClass = false
        var inQuote = false
        while index < characters.count {
            let c = characters[index]
            if inQuote {
                if c == "\\", index + 1 < characters.count, characters[index + 1] == "E" { inQuote = false; index += 1 }
            } else if c == "\\" {
                if index + 1 < characters.count, characters[index + 1] == "Q" { inQuote = true }
                index += 1
            } else if inClass {
                if c == "]" { inClass = false }
            } else if c == "[" {
                inClass = true
            } else if c == "(" {
                if index + 1 < characters.count, characters[index + 1] == "?" {
                    // Named group: (?<name>  — but not the look-behinds (?<= and (?<!
                    if index + 3 < characters.count, characters[index + 2] == "<", characters[index + 3] != "=", characters[index + 3] != "!" {
                        number += 1
                        var end = index + 3
                        while end < characters.count, characters[end] != ">" { end += 1 }
                        names[number] = String(characters[(index + 3)..<min(end, characters.count)])
                    }
                } else {
                    number += 1
                }
            }
            index += 1
        }
        return names
    }

    // MARK: Replacing

    /// Expands `$0`..`$99`, `${name}`, `$$`, `\n`, `\t` and `\\` for one match.
    static func expand(_ template: String, match: NSTextCheckingResult, in source: NSString, names: [Int: String]) -> String {
        let characters = Array(template)
        let byName = Dictionary(names.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var out = ""
        func group(_ number: Int) -> String {
            guard number < match.numberOfRanges else { return "" }
            let range = match.range(at: number)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
        var index = 0
        while index < characters.count {
            let c = characters[index]
            if c == "\\", index + 1 < characters.count {
                let next = characters[index + 1]
                switch next {
                case "n": out += "\n"
                case "t": out += "\t"
                case "r": out += "\r"
                case "\\", "$": out.append(next)
                default: out.append(c); out.append(next)
                }
                index += 2
            } else if c == "$", index + 1 < characters.count {
                let next = characters[index + 1]
                if next == "$" {
                    out += "$"; index += 2
                } else if next == "{", let close = characters[(index + 2)...].firstIndex(of: "}") {
                    let name = String(characters[(index + 2)..<close])
                    if let number = Int(name) { out += group(number) } else if let number = byName[name] { out += group(number) }
                    index = close + 1
                } else if next.isASCII, next.isNumber {
                    var digits = String(next)
                    if index + 2 < characters.count, characters[index + 2].isASCII, characters[index + 2].isNumber,
                       let two = Int(digits + String(characters[index + 2])), two < match.numberOfRanges {
                        digits += String(characters[index + 2])
                    }
                    out += group(Int(digits) ?? 0)
                    index += 1 + digits.count
                } else {
                    out.append(c); index += 1
                }
            } else {
                out.append(c); index += 1
            }
        }
        return out
    }

    private static func replace(in source: NSString, results: [NSTextCheckingResult], template: String, names: [Int: String]) -> String {
        var out = ""
        var cursor = 0
        for result in results {
            out += source.substring(with: NSRange(location: cursor, length: result.range.location - cursor))
            out += expand(template, match: result, in: source, names: names)
            cursor = result.range.location + result.range.length
        }
        out += source.substring(from: cursor)
        return out
    }

    // MARK: Errors

    /// A plain-words guess at what is wrong with a pattern the engine rejected.
    static func explain(_ pattern: String) -> String {
        var depth = 0, escaped = false, inClass = false
        for c in pattern {
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true } else if inClass { if c == "]" { inClass = false } } else if c == "[" { inClass = true }
            else if c == "(" { depth += 1 } else if c == ")" {
                depth -= 1
                if depth < 0 { return "There is a ) without a matching (." }
            }
        }
        if escaped { return "The pattern ends with a lone backslash. Add the character it should escape." }
        if inClass { return "A [ is never closed. Add a ]." }
        if depth > 0 { return "A ( is never closed. Add a )." }
        if pattern.range(of: #"(^|[(|])[*+?]"#, options: .regularExpression) != nil { return "A *, + or ? has nothing before it to repeat." }
        if pattern.range(of: #"\{\d*,?\d*\}\{"#, options: .regularExpression) != nil { return "Two repeat counts in a row are not allowed." }
        return "This is not a valid ICU regular expression. Check quantifiers like {2,1}, group names and escapes."
    }

    // MARK: Text helpers

    /// "1: first\n2: second" style listing for Copy Matches: one line per match.
    static func matchList(_ matches: [RegexMatch]) -> String {
        matches.map(\.text).joined(separator: "\n")
    }
}
