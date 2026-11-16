import AppKit
import KitCore

/// Turns an attributed string (as imported from DOCX, RTF, ODT...) into Markdown: headings from font
/// size, bold/italic/code/links from runs, lists from text lists, pictures saved to a folder.
struct MarkdownWriter {
    let imagesFolder: URL
    let imagesFolderName: String
    private var imageCount = 0

    init(imagesFolder: URL, imagesFolderName: String) {
        self.imagesFolder = imagesFolder
        self.imagesFolderName = imagesFolderName
    }

    mutating func write(_ text: NSAttributedString) throws -> String {
        let body = Self.bodySize(of: text)
        let whole = text.string as NSString
        var lines: [String] = []
        var previousWasList = false
        var location = 0
        while location < whole.length {
            let range = whole.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            let paragraph = text.attributedSubstring(from: range)
            let style = paragraph.length > 0 ? paragraph.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle : nil
            let isList = !(style?.textLists.isEmpty ?? true) || Self.typedMarker(in: paragraph.string) != nil
            let rendered = try render(paragraph, isList: isList, body: body, style: style)
            guard let line = rendered else {
                if previousWasList { lines.append(""); previousWasList = false }
                continue
            }
            if !isList || !previousWasList, let last = lines.last, !last.isEmpty { lines.append("") }
            lines.append(line)
            previousWasList = isList
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    // MARK: Paragraphs

    private mutating func render(_ paragraph: NSAttributedString, isList: Bool, body: CGFloat, style: NSParagraphStyle?) throws -> String? {
        var working = paragraph
        var prefix = ""
        if isList {
            let typed = Self.typedMarker(in: paragraph.string)
            working = Self.strippingListMarker(paragraph)
            let lists = style?.textLists ?? []
            let ordered = typed?.ordered ?? (lists.last?.markerFormat.rawValue ?? "").contains("decimal")
            let indent = String(repeating: "  ", count: max(lists.count - 1, 0))
            prefix = indent + (ordered ? "1. " : "- ")
        }
        let level = isList ? 0 : Self.headingLevel(of: working, body: body)
        let inline = try inlineMarkdown(working, bold: level == 0)
        let trimmed = inline.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if level > 0 { return String(repeating: "#", count: level) + " " + trimmed }
        return prefix + trimmed
    }

    /// Lists made by Word and friends often carry the bullet or number as text: "\t•\t" or "1.\t".
    static func typedMarker(in text: String) -> (length: Int, ordered: Bool)? {
        guard let range = text.range(of: #"^\t?(•|◦|▪|‣|·|\d{1,3}[.)])[\t ]"#, options: .regularExpression) else { return nil }
        let marker = text[range]
        return (text.distance(from: text.startIndex, to: range.upperBound), marker.contains { $0.isNumber })
    }

    /// Drops the marker text ("\t•\t") from a list paragraph; the Markdown marker replaces it.
    static func strippingListMarker(_ paragraph: NSAttributedString) -> NSAttributedString {
        if let typed = typedMarker(in: paragraph.string) {
            return paragraph.attributedSubstring(from: NSRange(location: typed.length, length: paragraph.length - typed.length))
        }
        let string = paragraph.string as NSString
        guard string.hasPrefix("\t") else { return paragraph }
        let afterFirst = string.range(of: "\t", options: [], range: NSRange(location: 1, length: string.length - 1))
        guard afterFirst.location != NSNotFound else { return paragraph }
        return paragraph.attributedSubstring(from: NSRange(location: NSMaxRange(afterFirst), length: string.length - NSMaxRange(afterFirst)))
    }

    static func bodySize(of text: NSAttributedString) -> CGFloat {
        var weights: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            weights[font.pointSize.rounded(), default: 0] += range.length
        }
        return weights.max { $0.value < $1.value }?.key ?? 12
    }

    static func headingLevel(of paragraph: NSAttributedString, body: CGFloat) -> Int {
        guard paragraph.length > 0 else { return 0 }
        var largest: CGFloat = 0
        var allBold = true
        paragraph.enumerateAttribute(.font, in: NSRange(location: 0, length: paragraph.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let visible = (paragraph.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if visible.isEmpty { return }
            largest = max(largest, font.pointSize)
            if !font.fontDescriptor.symbolicTraits.contains(.bold) { allBold = false }
        }
        let ratio = largest / max(body, 1)
        if ratio >= 1.8 { return 1 }
        if ratio >= 1.45 { return 2 }
        if ratio >= 1.2 { return 3 }
        if allBold && ratio >= 1.05 && paragraph.length < 120 { return 4 }
        return 0
    }

    // MARK: Inline

    private mutating func inlineMarkdown(_ paragraph: NSAttributedString, bold allowBold: Bool) throws -> String {
        var output = ""
        var failure: Error?
        let full = NSRange(location: 0, length: paragraph.length)
        paragraph.enumerateAttributes(in: full) { attributes, range, _ in
            let raw = (paragraph.string as NSString).substring(with: range)
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                do { output += try imageMarkdown(attachment) } catch { failure = error }
                return
            }
            let cleaned = raw.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\n", with: " ")
            guard !cleaned.isEmpty else { return }
            output += Self.styled(cleaned, attributes: attributes, allowBold: allowBold)
        }
        if let failure { throw failure }
        return output
    }

    static func styled(_ text: String, attributes: [NSAttributedString.Key: Any], allowBold: Bool) -> String {
        let leading = String(text.prefix { $0.isWhitespace })
        let trailing = text.count > leading.count ? String(text.reversed().prefix { $0.isWhitespace }.reversed()) : ""
        let core = text.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty else { return text }
        let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
        var result: String
        if traits.contains(.monoSpace) {
            result = "`\(core)`"
        } else {
            result = escape(core)
            if traits.contains(.bold) && allowBold { result = "**\(result)**" }
            if traits.contains(.italic) { result = "*\(result)*" }
        }
        if let link = linkTarget(attributes[.link]) { result = "[\(result)](\(link))" }
        return leading + result + trailing
    }

    private static func linkTarget(_ value: Any?) -> String? {
        if let url = value as? URL { return url.absoluteString }
        if let string = value as? String { return string }
        return nil
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\`*_[]<>".contains(character) { result.append("\\") }
            result.append(character)
        }
        if let first = result.first, "#>".contains(first) { result = "\\" + result }
        return result
    }

    private mutating func imageMarkdown(_ attachment: NSTextAttachment) throws -> String {
        let wrapped = attachment.fileWrapper
        guard var data = wrapped?.regularFileContents ?? attachment.contents else { return "" }
        var ext = wrapped?.preferredFilename.map { URL(fileURLWithPath: $0).pathExtension } ?? ""
        if ext.isEmpty {
            guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { return "" }
            data = png
            ext = "png"
        }
        imageCount += 1
        let fileName = "image-\(imageCount).\(ext)"
        try FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        try data.write(to: imagesFolder.appendingPathComponent(fileName))
        return "![image \(imageCount)](\(imagesFolderName.replacingOccurrences(of: " ", with: "%20"))/\(fileName))"
    }
}
