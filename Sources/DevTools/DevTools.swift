import SwiftUI
import KitCore

/// Registry for the developer tools.
public enum DevTools {
    @MainActor public static var all: [Tool] {
        // Registering the tools also resumes "clean links when I copy" if the user left it on.
        ClipboardCleaner.shared.resumeIfEnabled()
        return [
            Tool(id: "dev.json", name: "JSON Formatter", summary: "Pretty-print, minify and validate JSON with error positions.",
                 category: .developer, symbol: "curlybraces", keywords: ["json", "format", "minify", "validate", "pretty"]) { JSONFormatterView() },
            Tool(id: "dev.base64", name: "Base64", summary: "Encode and decode text and files, standard or URL-safe.",
                 category: .developer, symbol: "arrow.left.arrow.right", keywords: ["base64", "encode", "decode", "data uri"]) { Base64View() },
            Tool(id: "dev.hash", name: "Hash Generator", summary: "MD5, SHA-1 and SHA-2 checksums for text and files.",
                 category: .developer, symbol: "number", keywords: ["hash", "md5", "sha", "checksum", "digest"]) { HashView() },
            Tool(id: "dev.uuid", name: "UUID Generator", summary: "Random v4 and time-ordered v7 UUIDs, plus an inspector.",
                 category: .developer, symbol: "key.horizontal", keywords: ["uuid", "guid", "v4", "v7", "random id"]) { UUIDView() },
            Tool(id: "dev.jwt", name: "JWT Decoder", summary: "Read a token's header, payload and expiry, and check an HMAC signature.",
                 category: .developer, symbol: "lock.doc", keywords: ["jwt", "token", "json web token", "bearer", "hmac"]) { JWTView() },
            Tool(id: "dev.timestamp", name: "Timestamp Converter", summary: "Convert Unix times and dates between formats and time zones.",
                 category: .developer, symbol: "clock", keywords: ["timestamp", "unix", "epoch", "date", "time zone", "iso 8601"]) { TimestampView() },
            Tool(id: "dev.diff", name: "Diff Checker", summary: "Compare two texts or files line by line, side by side or inline.",
                 category: .developer, symbol: "arrow.triangle.branch", keywords: ["diff", "compare", "difference", "patch"]) { DiffView() },
            Tool(id: "dev.regex", name: "Regex Tester", summary: "Try a regular expression with live matches, groups and replace.",
                 category: .developer, symbol: "text.magnifyingglass", keywords: ["regex", "regexp", "regular expression", "match", "replace"]) { RegexView() },
            Tool(id: "dev.cleanlinks", name: "Clean Links", summary: "Strip tracking parameters and unwrap redirects from links.",
                 category: .developer, symbol: "link", keywords: ["url", "link", "tracking", "utm", "clean", "redirect"]) { CleanLinksView() },
            Tool(id: "dev.coordinates", name: "Coordinate Picker", summary: "Pick a point on a map and copy it in every common format.",
                 category: .developer, symbol: "mappin.and.ellipse", keywords: ["coordinates", "latitude", "longitude", "gps", "map", "geocode", "dms"]) { CoordinateView() },
            Tool(id: "dev.unicode", name: "Unicode Inspector", summary: "Find hidden characters and look-alike letters, and list every code point.",
                 category: .developer, symbol: "textformat.abc", keywords: ["unicode", "zero width", "invisible", "homoglyph", "code point", "characters"]) { UnicodeView() },
            Tool(id: "dev.lorem", name: "Lorem Ipsum", summary: "Placeholder words, sentences or paragraphs as text, HTML or Markdown.",
                 category: .developer, symbol: "text.alignleft", keywords: ["lorem", "ipsum", "placeholder", "dummy text"]) { LoremView() },
        ]
    }
}
