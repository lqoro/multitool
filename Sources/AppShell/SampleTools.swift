#if DEBUG
import SwiftUI
import KitCore

/// Placeholder tools so the shell can be run on its own while the real tool modules are empty.
enum SampleTools {
    static let all: [Tool] = [
        sample("sample.compress", "Compress Video", "Make videos smaller", .video, "film.stack"),
        sample("sample.gif", "Video to GIF", "Turn a clip into a GIF", .video, "photo.on.rectangle"),
        sample("sample.trim", "Trim Audio", "Cut the start and end of a recording", .audio, "scissors"),
        sample("sample.resize", "Resize Images", "Change image dimensions in bulk", .images, "arrow.up.left.and.arrow.down.right"),
        sample("sample.merge", "Merge PDFs", "Join several PDFs into one", .docs, "doc.on.doc"),
        sample("sample.count", "Word Count", "Count words and characters", .text, "textformat.123"),
        sample("sample.rename", "Batch Rename", "Rename many files at once", .files, "pencil"),
        sample("sample.caffeinate", "Keep Awake", "Stop the Mac from sleeping", .mac, "cup.and.saucer"),
        sample("sample.json", "JSON Formatter", "Pretty-print and validate JSON", .developer, "curlybraces"),
    ]

    private static func sample(_ id: String, _ name: String, _ summary: String, _ category: ToolCategory, _ symbol: String) -> Tool {
        Tool(id: id, name: name, summary: summary, category: category, symbol: symbol, keywords: ["sample"]) {
            SampleToolView(name: name)
        }
    }
}

private struct SampleToolView: View {
    let name: String
    @Environment(\.openTool) private var openTool

    var body: some View {
        VStack(spacing: 10) {
            Text("Sample content for \(name)").foregroundStyle(.secondary)
            Button("Open Word Count") { openTool("sample.count") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
