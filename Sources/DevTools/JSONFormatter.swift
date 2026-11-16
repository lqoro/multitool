import Foundation

/// A mistake in JSON text, with a 1-based line and column.
struct JSONError: Error, Equatable {
    let message: String
    let line: Int
    let column: Int
}

/// Parsed JSON that keeps key order, duplicate keys and the exact spelling of every scalar.
indirect enum JSONNode: Equatable {
    struct Member: Equatable {
        /// The key exactly as written, including its quotes.
        let key: String
        let value: JSONNode
    }

    case object([Member])
    case array([JSONNode])
    /// A string, number, true, false or null, exactly as written.
    case scalar(String)
}

enum JSONIndent: String, CaseIterable, Identifiable {
    case two = "2 spaces", four = "4 spaces", tab = "Tabs"
    var id: String { rawValue }
    var unit: String {
        switch self {
        case .two: "  "
        case .four: "    "
        case .tab: "\t"
        }
    }
}

enum JSONStyle: Equatable {
    case pretty(JSONIndent)
    case minified
}

enum JSONFormatter {
    /// Parses and re-renders `text`. Fails with the position of the first mistake.
    static func format(_ text: String, style: JSONStyle, sortKeys: Bool = false) -> Result<String, JSONError> {
        parse(text).map { render($0, style: style, sortKeys: sortKeys) }
    }

    static func parse(_ text: String) -> Result<JSONNode, JSONError> {
        var parser = JSONParser(text)
        do { return .success(try parser.parseDocument()) } catch let error as JSONError { return .failure(error) } catch {
            return .failure(JSONError(message: error.localizedDescription, line: 1, column: 1))
        }
    }

    static func render(_ node: JSONNode, style: JSONStyle, sortKeys: Bool = false) -> String {
        var out = ""
        write(node, style: style, sortKeys: sortKeys, depth: 0, into: &out)
        return out
    }

    private static func write(_ node: JSONNode, style: JSONStyle, sortKeys: Bool, depth: Int, into out: inout String) {
        func newline(_ level: Int) {
            guard case .pretty(let indent) = style else { return }
            out += "\n" + String(repeating: indent.unit, count: level)
        }
        switch node {
        case .scalar(let raw):
            out += raw
        case .array(let items):
            guard !items.isEmpty else { out += "[]"; return }
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                newline(depth + 1)
                write(item, style: style, sortKeys: sortKeys, depth: depth + 1, into: &out)
            }
            newline(depth)
            out += "]"
        case .object(let members):
            guard !members.isEmpty else { out += "{}"; return }
            let ordered = sortKeys
                ? members.enumerated().sorted { ($0.element.key, $0.offset) < ($1.element.key, $1.offset) }.map(\.element)
                : members
            out += "{"
            for (index, member) in ordered.enumerated() {
                if index > 0 { out += "," }
                newline(depth + 1)
                out += member.key
                out += style == .minified ? ":" : ": "
                write(member.value, style: style, sortKeys: sortKeys, depth: depth + 1, into: &out)
            }
            newline(depth)
            out += "}"
        }
    }
}

private struct JSONParser {
    private static let maxDepth = 200
    private let bytes: [UInt8]
    private var index = 0
    private var depth = 0

    init(_ text: String) { bytes = Array(text.utf8) }

    mutating func parseDocument() throws -> JSONNode {
        skipWhitespace()
        guard index < bytes.count else { throw fail("There is nothing to format yet.") }
        let value = try parseValue()
        skipWhitespace()
        if index < bytes.count { throw fail("Unexpected text after the end of the JSON.") }
        return value
    }

    private func fail(_ message: String, at position: Int? = nil) -> JSONError {
        let position = min(position ?? index, bytes.count)
        let before = bytes[0..<position]
        let line = before.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
        let lineStart = (before.lastIndex(of: 0x0A) ?? -1) + 1
        let column = String(decoding: bytes[lineStart..<position], as: UTF8.self).count + 1
        return JSONError(message: message, line: line, column: column)
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    private mutating func parseValue() throws -> JSONNode {
        guard index < bytes.count else { throw fail("A value is expected here, but the JSON ends.") }
        switch bytes[index] {
        case UInt8(ascii: "{"): return try parseObject()
        case UInt8(ascii: "["): return try parseArray()
        case UInt8(ascii: "\""): return .scalar(try parseString())
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .scalar(try parseNumber())
        case UInt8(ascii: "'"): throw fail("Strings need double quotes, not single quotes.")
        case UInt8(ascii: ","): throw fail("Unexpected comma. A value is missing before it.")
        case UInt8(ascii: "]"), UInt8(ascii: "}"): throw fail("A value is expected here, not a closing bracket.")
        default: return .scalar(try parseLiteral())
        }
    }

    private mutating func enter() throws {
        depth += 1
        if depth > Self.maxDepth { throw fail("The JSON is nested more than \(Self.maxDepth) levels deep.") }
        index += 1
    }

    private mutating func parseObject() throws -> JSONNode {
        let start = index
        try enter()
        defer { depth -= 1 }
        var members: [JSONNode.Member] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object([]) }
        while true {
            skipWhitespace()
            guard index < bytes.count else { throw fail("This { is never closed. Add a }.", at: start) }
            guard bytes[index] == UInt8(ascii: "\"") else {
                if bytes[index] == UInt8(ascii: "}"), !members.isEmpty { throw fail("Trailing comma before }. Remove the last comma.") }
                throw fail("Object keys must be in double quotes.")
            }
            let key = try parseString()
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw fail("A colon is expected after the key.") }
            index += 1
            skipWhitespace()
            members.append(.init(key: key, value: try parseValue()))
            skipWhitespace()
            guard index < bytes.count else { throw fail("This { is never closed. Add a }.", at: start) }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(members) }
            throw fail("A comma or } is expected after the value.")
        }
    }

    private mutating func parseArray() throws -> JSONNode {
        let start = index
        try enter()
        defer { depth -= 1 }
        var items: [JSONNode] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array([]) }
        while true {
            skipWhitespace()
            guard index < bytes.count else { throw fail("This [ is never closed. Add a ].", at: start) }
            if bytes[index] == UInt8(ascii: "]"), !items.isEmpty { throw fail("Trailing comma before ]. Remove the last comma.") }
            items.append(try parseValue())
            skipWhitespace()
            guard index < bytes.count else { throw fail("This [ is never closed. Add a ].", at: start) }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
            throw fail("A comma or ] is expected after the value.")
        }
    }

    /// Returns the string exactly as written, quotes included.
    private mutating func parseString() throws -> String {
        let start = index
        index += 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                index += 1
                return String(decoding: bytes[start..<index], as: UTF8.self)
            }
            if byte == 0x0A || byte == 0x0D { throw fail("This string is never closed. Add a closing quote.", at: start) }
            if byte < 0x20 { throw fail("Tabs and control characters must be escaped inside a string.") }
            if byte == UInt8(ascii: "\\") {
                guard index + 1 < bytes.count else { break }
                let next = bytes[index + 1]
                if next == UInt8(ascii: "u") {
                    let hex = bytes[min(index + 2, bytes.count)..<min(index + 6, bytes.count)]
                    guard hex.count == 4, hex.allSatisfy({ isHexDigit($0) }) else { throw fail("\\u must be followed by four hex digits.") }
                    index += 6
                } else if Array("\"\\/bfnrt".utf8).contains(next) {
                    index += 2
                } else {
                    throw fail("Invalid escape. Only \\\" \\\\ \\/ \\b \\f \\n \\r \\t and \\u are allowed.")
                }
                continue
            }
            index += 1
        }
        throw fail("This string is never closed. Add a closing quote.", at: start)
    }

    private func isHexDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }

    private func isDigit(_ position: Int) -> Bool {
        position < bytes.count && (0x30...0x39).contains(bytes[position])
    }

    private mutating func parseNumber() throws -> String {
        let start = index
        if bytes[index] == UInt8(ascii: "-") { index += 1 }
        guard isDigit(index) else { throw fail("A digit is expected after the minus sign.") }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
            if isDigit(index) { throw fail("Numbers can't start with extra zeros.", at: start) }
        } else {
            while isDigit(index) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard isDigit(index) else { throw fail("A digit is expected after the decimal point.") }
            while isDigit(index) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            guard isDigit(index) else { throw fail("A digit is expected in the exponent.") }
            while isDigit(index) { index += 1 }
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func parseLiteral() throws -> String {
        for word in ["true", "false", "null"] where bytes[index...].starts(with: Array(word.utf8)) {
            index += word.utf8.count
            return word
        }
        throw fail("Unexpected text. Put text in double quotes, and write true, false and null in lowercase.")
    }
}
