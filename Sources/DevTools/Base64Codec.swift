import Foundation

enum Base64Codec {
    struct DecodeError: Error, Equatable {
        let message: String
        /// 1-based position of the offending character in the input, when there is one.
        let position: Int?
    }

    struct Decoded: Equatable {
        let data: Data
        /// From a `data:` prefix, if the input had one.
        let mimeType: String?
    }

    /// `wrap` is a line length (64 for PEM, 76 for MIME) or 0 for a single line.
    static func encode(_ data: Data, urlSafe: Bool = false, wrap: Int = 0) -> String {
        var text = data.base64EncodedString()
        if urlSafe {
            text = text.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            text = String(text.prefix { $0 != "=" })
        }
        guard wrap > 0, text.count > wrap else { return text }
        let characters = Array(text)
        return stride(from: 0, to: characters.count, by: wrap)
            .map { String(characters[$0..<min($0 + wrap, characters.count)]) }
            .joined(separator: "\n")
    }

    static func dataURI(_ data: Data, mimeType: String) -> String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }

    /// Accepts standard and URL-safe alphabets, optional padding, whitespace and a `data:` prefix.
    static func decode(_ text: String) -> Result<Decoded, DecodeError> {
        let characters = Array(text)
        var start = 0
        var mimeType: String?
        let leading = characters.firstIndex { !$0.isWhitespace } ?? characters.count
        if String(characters[leading...].prefix(5)).lowercased() == "data:" {
            guard let comma = characters[leading...].firstIndex(of: ",") else {
                return .failure(.init(message: "This data: link has no comma before its content.", position: nil))
            }
            let header = String(characters[(leading + 5)..<comma])
            guard header.lowercased().hasSuffix(";base64") else {
                return .failure(.init(message: "This data: link is not Base64-encoded.", position: nil))
            }
            let type = header.split(separator: ";").first.map(String.init) ?? ""
            mimeType = type.isEmpty || type.lowercased() == "base64" ? nil : type
            start = comma + 1
        }

        var cleaned = ""
        var sawPadding = false
        for position in start..<characters.count {
            let character = characters[position]
            if character.isWhitespace { continue }
            if character == "=" { sawPadding = true; continue }
            let mapped: Character = character == "-" ? "+" : character == "_" ? "/" : character
            let isAlphabet = mapped.isASCII && (mapped.isLetter || mapped.isNumber || mapped == "+" || mapped == "/")
            guard isAlphabet, !sawPadding else {
                let reason = isAlphabet ? "comes after the = padding" : "is not a Base64 character"
                return .failure(.init(message: "“\(character)” at position \(position + 1) \(reason).", position: position + 1))
            }
            cleaned.append(mapped)
        }
        guard cleaned.count % 4 != 1 else {
            return .failure(.init(message: "The Base64 is cut off: its length can't be right. A character is missing or extra.", position: nil))
        }
        cleaned += String(repeating: "=", count: (4 - cleaned.count % 4) % 4)
        guard let data = Data(base64Encoded: cleaned) else {
            return .failure(.init(message: "This is not valid Base64.", position: nil))
        }
        return .success(Decoded(data: data, mimeType: mimeType))
    }
}
