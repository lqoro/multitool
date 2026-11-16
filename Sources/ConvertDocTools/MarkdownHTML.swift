import Foundation

enum MarkdownStyle: String, CaseIterable, Identifiable {
    case clean = "Clean"
    case github = "GitHub-like"
    var id: String { rawValue }
}

/// Small Markdown to HTML converter: headings, paragraphs, emphasis, code, links, images, quotes,
/// nested lists, task lists, tables, rules and raw HTML blocks.
enum MarkdownHTML {
    /// A complete HTML page. Relative image paths are resolved against `baseURL`.
    static func page(from markdown: String, title: String, style: MarkdownStyle, baseURL: URL?) -> String {
        let body = blocks(markdown.replacingOccurrences(of: "\r\n", with: "\n"), baseURL: baseURL)
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>\(css(for: style))</style></head><body><article>\(body)</article></body></html>
        """
    }

    // MARK: Blocks

    static func blocks(_ text: String, baseURL: URL?) -> String {
        let lines = text.components(separatedBy: "\n")
        var html = ""
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { index += 1; continue }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[index]); index += 1
                }
                index += 1
                let cls = language.isEmpty ? "" : " class=\"language-\(escape(language))\""
                html += "<pre><code\(cls)>\(escape(code.joined(separator: "\n")))</code></pre>\n"
            } else if let level = headingLevel(trimmed) {
                let content = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
                html += "<h\(level)>\(inline(content, baseURL: baseURL))</h\(level)>\n"
                index += 1
            } else if isRule(trimmed) {
                html += "<hr>\n"; index += 1
            } else if trimmed.hasPrefix(">") {
                var quote: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var stripped = lines[index].trimmingCharacters(in: .whitespaces).dropFirst()
                    if stripped.hasPrefix(" ") { stripped = stripped.dropFirst() }
                    quote.append(String(stripped)); index += 1
                }
                html += "<blockquote>\(blocks(quote.joined(separator: "\n"), baseURL: baseURL))</blockquote>\n"
            } else if listMarker(line) != nil {
                var items: [String] = []
                while index < lines.count {
                    let current = lines[index]
                    if current.trimmingCharacters(in: .whitespaces).isEmpty {
                        let hasMore = index + 1 < lines.count && (listMarker(lines[index + 1]) != nil || lines[index + 1].hasPrefix("  "))
                        if !hasMore { break }
                        index += 1
                        continue
                    }
                    if listMarker(current) == nil && !(current.hasPrefix(" ") || current.hasPrefix("\t")) { break }
                    items.append(current)
                    index += 1
                }
                html += list(items, baseURL: baseURL)
            } else if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                var rows = [lines[index]]
                let separator = lines[index + 1]
                index += 2
                while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(lines[index]); index += 1
                }
                html += table(rows, separator: separator, baseURL: baseURL)
            } else if trimmed.hasPrefix("<"), trimmed.range(of: #"^</?[A-Za-z][^>]*>"#, options: .regularExpression) != nil {
                var raw: [String] = []
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    raw.append(lines[index]); index += 1
                }
                html += raw.joined(separator: "\n") + "\n"
            } else {
                var paragraph: [String] = []
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    if next.isEmpty || headingLevel(next) != nil || next.hasPrefix("```") || next.hasPrefix(">") || isRule(next) || (!paragraph.isEmpty && listMarker(lines[index]) != nil) { break }
                    paragraph.append(lines[index]); index += 1
                }
                let joined = paragraph.joined(separator: "\n")
                html += "<p>\(inline(joined, baseURL: baseURL))</p>\n"
            }
        }
        return html
    }

    private static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " || trimmed.count == hashes else { return nil }
        return hashes
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    // MARK: Lists

    /// (indent, ordered, text after the marker) for a list line.
    static func listMarker(_ line: String) -> (indent: Int, ordered: Bool, text: String)? {
        guard let match = line.range(of: #"^(\s*)([-*+]|\d+[.)])\s+"#, options: .regularExpression) else { return nil }
        let prefix = String(line[match])
        let indent = prefix.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let marker = prefix.trimmingCharacters(in: .whitespaces)
        return (indent, marker.first?.isNumber == true, String(line[match.upperBound...]))
    }

    private static func list(_ lines: [String], baseURL: URL?) -> String {
        guard let first = lines.first.flatMap(listMarker) else { return "" }
        let baseIndent = first.indent
        var items: [(text: String, children: [String])] = []
        for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if let marker = listMarker(line), marker.indent <= baseIndent {
                items.append((marker.text, []))
            } else if !items.isEmpty {
                items[items.count - 1].children.append(line)
            }
        }
        let tag = first.ordered ? "ol" : "ul"
        var html = "<\(tag)>\n"
        for item in items {
            var text = item.text
            var checkbox = ""
            if text.hasPrefix("[ ] ") { checkbox = "<input type=\"checkbox\" disabled> "; text = String(text.dropFirst(4)) }
            else if text.lowercased().hasPrefix("[x] ") { checkbox = "<input type=\"checkbox\" checked disabled> "; text = String(text.dropFirst(4)) }
            let nested = item.children.isEmpty ? "" : "\n" + (item.children.first.flatMap(listMarker) != nil ? list(item.children, baseURL: baseURL) : "<p>\(inline(item.children.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " "), baseURL: baseURL))</p>")
            html += "<li>\(checkbox)\(inline(text, baseURL: baseURL))\(nested)</li>\n"
        }
        return html + "</\(tag)>\n"
    }

    // MARK: Tables

    private static func cells(_ row: String) -> [String] {
        var trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let parts = cells(line)
        return !parts.isEmpty && line.contains("-") && parts.allSatisfy { $0.range(of: #"^:?-{1,}:?$"#, options: .regularExpression) != nil }
    }

    private static func table(_ rows: [String], separator: String, baseURL: URL?) -> String {
        let alignments = cells(separator).map { cell -> String in
            if cell.hasPrefix(":") && cell.hasSuffix(":") { return "center" }
            return cell.hasSuffix(":") ? "right" : "left"
        }
        func row(_ line: String, tag: String) -> String {
            let parts = cells(line).enumerated().map { offset, cell in
                let align = offset < alignments.count ? alignments[offset] : "left"
                return "<\(tag) style=\"text-align:\(align)\">\(inline(cell, baseURL: baseURL))</\(tag)>"
            }
            return "<tr>\(parts.joined())</tr>"
        }
        let head = row(rows[0], tag: "th")
        let body = rows.dropFirst().map { row($0, tag: "td") }.joined(separator: "\n")
        return "<table>\n<thead>\(head)</thead>\n<tbody>\n\(body)\n</tbody></table>\n"
    }

    // MARK: Inline

    static func inline(_ source: String, baseURL: URL?) -> String {
        var codeSpans: [String] = []
        var text = replace(#"(`+)(.+?)\1"#, in: source) { groups in
            codeSpans.append("<code>\(escape(groups[2].trimmingCharacters(in: .whitespaces)))</code>")
            return "\u{1}\(codeSpans.count - 1)\u{2}"
        }
        text = escape(text, quotes: false)
        text = replace(#"!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^)]*&quot;)?\)"#, in: text) { g in
            "<img src=\"\(resolve(unescape(g[2]), baseURL: baseURL))\" alt=\"\(g[1])\">"
        }
        text = replace(#"\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^)]*&quot;)?\)"#, in: text) { g in
            "<a href=\"\(g[2])\">\(g[1])</a>"
        }
        text = replace(#"&lt;(https?://[^&\s]+)&gt;"#, in: text) { g in "<a href=\"\(g[1])\">\(g[1])</a>" }
        text = replace(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, in: text) { "<strong>\($0[1])</strong>" }
        text = replace(#"(?<![\w])__(?=\S)(.+?)(?<=\S)__(?![\w])"#, in: text) { "<strong>\($0[1])</strong>" }
        text = replace(#"\*(?=\S)(.+?)(?<=\S)\*"#, in: text) { "<em>\($0[1])</em>" }
        text = replace(#"(?<![\w])_(?=\S)(.+?)(?<=\S)_(?![\w])"#, in: text) { "<em>\($0[1])</em>" }
        text = replace(#"~~(?=\S)(.+?)(?<=\S)~~"#, in: text) { "<del>\($0[1])</del>" }
        text = text.replacingOccurrences(of: #"(  |\\)\n"#, with: "<br>\n", options: .regularExpression)
        return replace("\u{1}(\\d+)\u{2}", in: text) { codeSpans[Int($0[1]) ?? 0] }
    }

    private static func resolve(_ path: String, baseURL: URL?) -> String {
        guard let baseURL, !path.contains("://"), !path.hasPrefix("data:"), !path.hasPrefix("/") else { return path }
        let decoded = path.removingPercentEncoding ?? path
        return URL(fileURLWithPath: decoded, relativeTo: baseURL).absoluteURL.absoluteString
    }

    static func escape(_ text: String, quotes: Bool = true) -> String {
        var result = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if quotes { result = result.replacingOccurrences(of: "\"", with: "&quot;") }
        return result
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func replace(_ pattern: String, in text: String, _ transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups = (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : ns.substring(with: match.range(at: $0)) }
            result += transform(groups)
            last = NSMaxRange(match.range)
        }
        return result + ns.substring(from: last)
    }
}
