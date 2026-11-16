import SwiftUI
import KitCore

struct MergeTool: View {
    @State private var bookmarks = false

    var body: some View {
        BatchToolView(toolName: "Merge PDFs", accepts: [.pdf, .image], actionTitle: "Merge", dropPrompt: "Drop PDFs and images") {
            OptionsPanel {
                OptionRow("Add a bookmark for each file") { Toggle("", isOn: $bookmarks).toggleStyle(.switch) }
                OptionNote("Images become one page each at their own size.")
            }
        } processAll: { urls, folder, progress in
            let withBookmarks = bookmarks
            return [try await offMain {
                let merged = try PDFOps.merge(urls, bookmarks: withBookmarks, progress: progress)
                return try save(merged, in: folder, name: "Merged")
            }]
        }
    }
}
