import Foundation
import KitCore

/// Editable document formats handled by Convert Documents.
enum DocFormat: String, CaseIterable, Identifiable {
    case docx, doc, odt, rtf, html, txt, md

    var id: String { rawValue }

    var title: String {
        switch self {
        case .docx: "Word (.docx)"
        case .doc: "Word 97 (.doc)"
        case .odt: "OpenDocument (.odt)"
        case .rtf: "Rich Text (.rtf)"
        case .html: "HTML (.html)"
        case .txt: "Plain Text (.txt)"
        case .md: "Markdown (.md)"
        }
    }

    /// Extensions accepted as input for this format.
    static func from(extension ext: String) -> DocFormat? {
        switch ext.lowercased() {
        case "docx": .docx
        case "doc": .doc
        case "odt": .odt
        case "rtf", "rtfd": .rtf
        case "html", "htm": .html
        case "txt", "text": .txt
        case "md", "markdown": .md
        default: nil
        }
    }

    static let inputExtensions = ["docx", "doc", "odt", "rtf", "rtfd", "html", "htm", "txt", "text", "md", "markdown"]

    /// Format name understood by `textutil -convert`. Markdown is handled separately.
    var textutilName: String? { self == .md ? nil : rawValue }
}

enum DocConversion {
    static let textutil = "/usr/bin/textutil"

    /// Converts `input` to `format`, writing into `folder`. Returns every file written.
    static func convert(_ input: URL, to format: DocFormat, in folder: URL) async throws -> [URL] {
        guard let source = DocFormat.from(extension: input.pathExtension) else {
            throw ToolError("\(input.lastPathComponent) is not a supported document type.")
        }
        // Work inside a private temp directory so textutil's side files (images) never land elsewhere.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("convertdocs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var name = input.deletingPathExtension().lastPathComponent
        // The .md and its pictures folder must share one base name, or the picture links break.
        if format == .md && source != .md { name = uniqueMarkdownName(name, in: folder) }
        let produced: [URL]
        if format == .md {
            produced = try await toMarkdown(input, source: source, name: name, scratch: scratch)
        } else if source == .md {
            produced = try await fromMarkdown(input, to: format, name: name, scratch: scratch)
        } else {
            produced = try await viaTextutil(input, to: format, name: name, scratch: scratch)
        }
        return try move(produced, into: folder, format: format)
    }

    /// A base name for which neither `<name>.md` nor `<name>_images` exists in `folder`.
    static func uniqueMarkdownName(_ name: String, in folder: URL) -> String {
        let fm = FileManager.default
        var candidate = name
        var number = 2
        while fm.fileExists(atPath: folder.appendingPathComponent("\(candidate).md").path)
                || fm.fileExists(atPath: folder.appendingPathComponent("\(candidate)_images").path) {
            candidate = "\(name) \(number)"
            number += 1
        }
        return candidate
    }

    // MARK: textutil

    private static func viaTextutil(_ input: URL, to format: DocFormat, name: String, scratch: URL) async throws -> [URL] {
        guard let target = format.textutilName else { throw ToolError("Unsupported output format.") }
        let output = scratch.appendingPathComponent("\(name).\(target)")
        try await run(textutil, ["-convert", target, "-output", output.path, input.path], cwd: scratch)
        var files = [output]
        // RTF cannot hold pictures; when the document has some, produce RTFD (a bundle) instead.
        if format == .rtf {
            let bundle = scratch.appendingPathComponent("\(name).rtfd")
            try await run(textutil, ["-convert", "rtfd", "-output", bundle.path, input.path], cwd: scratch)
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: bundle.path)) ?? []
            if contents.contains(where: { $0 != "TXT.rtf" }) {
                return [bundle]
            } else {
                try? FileManager.default.removeItem(at: bundle)
            }
        }
        // textutil writes pictures it cannot embed next to the output (HTML, DOC...).
        let extras = (try? FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)) ?? []
        let known = Set(files.map(\.lastPathComponent) + ["\(name).rtfd", "\(name).src.html"])
        for extra in extras where !known.contains(extra.lastPathComponent) {
            files.append(extra)
        }
        return files
    }

    private static func run(_ tool: String, _ args: [String], cwd: URL) async throws {
        let result = try await Shell.run(tool, args, currentDirectory: cwd)
        guard result.succeeded else {
            throw ToolError(result.errorTail.isEmpty ? "textutil could not convert this file." : result.errorTail)
        }
    }

    // MARK: Markdown

    private static func fromMarkdown(_ input: URL, to format: DocFormat, name: String, scratch: URL) async throws -> [URL] {
        let markdown = try readText(input)
        let htmlURL = scratch.appendingPathComponent("\(name).src.html")
        let html = MarkdownHTML.page(from: markdown, title: name, style: .clean, baseURL: input.deletingLastPathComponent())
        try html.write(to: htmlURL, atomically: true, encoding: .utf8)
        let converted = try await viaTextutil(htmlURL, to: format, name: name, scratch: scratch)
        return converted
    }

    private static func toMarkdown(_ input: URL, source: DocFormat, name: String, scratch: URL) async throws -> [URL] {
        let output = scratch.appendingPathComponent("\(name).md")
        if source == .md {
            try FileManager.default.copyItem(at: input, to: output)
            return [output]
        }
        let imagesFolderName = "\(name)_images"
        let imagesFolder = scratch.appendingPathComponent(imagesFolderName, isDirectory: true)
        let attributed = try await AttributedReader.read(input)
        var writer = MarkdownWriter(imagesFolder: imagesFolder, imagesFolderName: imagesFolderName)
        let markdown = try writer.write(attributed)
        try markdown.write(to: output, atomically: true, encoding: .utf8)
        return FileManager.default.fileExists(atPath: imagesFolder.path) ? [output, imagesFolder] : [output]
    }

    static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        throw ToolError("\(url.lastPathComponent) is not readable text.")
    }

    // MARK: Moving results

    /// Moves produced files into `folder`, renaming on collision. Several files (a document plus its
    /// pictures) go into their own subfolder so links keep working.
    private static func move(_ files: [URL], into folder: URL, format: DocFormat) throws -> [URL] {
        var destination = folder
        var result: [URL] = []
        if files.count > 1 && format != .md {
            let name = files[0].deletingPathExtension().lastPathComponent
            destination = Output.uniqueURL(in: folder, name: name, ext: "")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            result = [destination]
            for file in files { try FileManager.default.moveItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent)) }
            return result
        }
        for file in files {
            let target = Output.uniqueURL(in: destination, name: file.deletingPathExtension().lastPathComponent, ext: file.pathExtension)
            try FileManager.default.moveItem(at: file, to: target)
            result.append(target)
        }
        return result
    }
}
