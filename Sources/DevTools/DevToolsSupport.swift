import AppKit
import SwiftUI
import KitCore
import UniformTypeIdentifiers

enum DevFiles {
    static let maxTextBytes: Int64 = 50_000_000

    /// Reads a UTF-8 text file, with a clear message when it is too big or not text.
    static func readText(_ url: URL) throws -> String {
        guard Files.size(url) <= maxTextBytes else { throw ToolError("\(url.lastPathComponent) is larger than 50 MB.") }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else { throw ToolError("\(url.lastPathComponent) is not UTF-8 text.") }
        return text
    }

    /// Asks where to save and writes `data`. Returns the file written, or nil if cancelled.
    @MainActor
    static func save(_ data: Data, suggestedName: String, type: UTType? = nil) throws -> URL? {
        guard let url = Files.pickSaveLocation(suggestedName: suggestedName, type: type) else { return nil }
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// "Label    value    [copy]" line.
struct ValueRow: View {
    let label: String
    let value: String
    var monospaced = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(.callout, design: .monospaced) : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Output.copy(value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
            .accessibilityLabel("Copy \(label)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Titled card with a free-form body.
struct DevCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Editable monospaced text with coloured highlight ranges drawn behind the text.
struct HighlightTextView: NSViewRepresentable {
    struct Highlight: Equatable {
        let range: NSRange
        let color: NSColor
    }

    @Binding var text: String
    var highlights: [Highlight]
    var editable = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        view.isEditable = editable
        if view.string != text {
            context.coordinator.isUpdating = true
            view.string = text
            context.coordinator.isUpdating = false
        }
        guard let layout = view.layoutManager else { return }
        let length = (view.string as NSString).length
        let whole = NSRange(location: 0, length: length)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
        for highlight in highlights {
            guard NSMaxRange(highlight.range) <= length else { continue }
            layout.addTemporaryAttribute(.backgroundColor, value: highlight.color, forCharacterRange: highlight.range)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HighlightTextView
        var isUpdating = false
        init(_ parent: HighlightTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}

enum TextPosition {
    /// UTF-16 range of the character at a 1-based line and column (a zero-length range at the end of the text).
    static func range(line: Int, column: Int, in text: String) -> NSRange {
        let source = text as NSString
        var lineStart = 0
        var current = 1
        while current < line {
            let next = source.range(of: "\n", range: NSRange(location: lineStart, length: source.length - lineStart))
            if next.location == NSNotFound { return NSRange(location: source.length, length: 0) }
            lineStart = next.location + 1
            current += 1
        }
        let lineEnd = source.range(of: "\n", range: NSRange(location: lineStart, length: source.length - lineStart))
        let end = lineEnd.location == NSNotFound ? source.length : lineEnd.location
        var location = lineStart
        var remaining = max(column - 1, 0)
        while remaining > 0, location < end {
            location = NSMaxRange(source.rangeOfComposedCharacterSequence(at: location))
            remaining -= 1
        }
        location = min(location, end)
        if location < end { return source.rangeOfComposedCharacterSequence(at: location) }
        return NSRange(location: location, length: 0)
    }
}

/// Card with Paste / Clear / Open buttons around an editable highlighted text area. Dropping a text file loads it.
struct DevInputCard: View {
    let title: String
    @Binding var text: String
    var highlights: [HighlightTextView.Highlight] = []
    var placeholder = ""
    var fileTypes: [UTType] = [.text]
    @Binding var loadError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Open…") { if let url = Files.pick(types: fileTypes, multiple: false).first { load(url) } }
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Clear") { text = "" }.disabled(text.isEmpty)
            }
            .controlSize(.small)
            ZStack(alignment: .topLeading) {
                HighlightTextView(text: $text, highlights: highlights)
                if text.isEmpty && !placeholder.isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, 9).padding(.vertical, 6).allowsHitTesting(false)
                }
            }
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in if let url = urls.first { load(url) } }
    }

    private func load(_ url: URL) {
        do {
            text = try DevFiles.readText(url)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
