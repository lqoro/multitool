import SwiftUI
import KitCore

struct SplitTool: View {
    enum Mode: String, CaseIterable, Identifiable {
        case everyPage, everyFew, ranges
        var id: String { rawValue }
        var title: String {
            switch self {
            case .everyPage: "Every page"
            case .everyFew: "Every few pages"
            case .ranges: "Custom ranges"
            }
        }
    }

    @State private var mode = Mode.everyPage
    @State private var pagesPerFile = 2
    @State private var ranges = ""

    private var splitMode: SplitMode {
        switch mode {
        case .everyPage: .everyPage
        case .everyFew: .every(pagesPerFile)
        case .ranges: .ranges(ranges)
        }
    }

    var body: some View {
        BatchToolView(toolName: "Split PDF", accepts: [.pdf], actionTitle: "Split", dropPrompt: "Drop PDFs",
                      canRun: mode != .ranges || !ranges.trimmingCharacters(in: .whitespaces).isEmpty) {
            OptionsPanel {
                Picker("Split", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                switch mode {
                case .everyPage:
                    OptionNote("Each page is saved as its own PDF.")
                case .everyFew:
                    OptionRow("Pages per file") {
                        Stepper("\(pagesPerFile)", value: $pagesPerFile, in: 1...999).labelsHidden()
                        Text("\(pagesPerFile)").monospacedDigit()
                    }
                case .ranges:
                    TextField("1-3, 4-8, 9-", text: $ranges).textFieldStyle(.roundedBorder)
                    OptionNote("Each range becomes its own PDF. 9- runs to the last page.")
                }
            }
        } process: { job in
            let mode = splitMode
            return try await offMain {
                let document = try PDFOps.open(job.input)
                let base = job.input.deletingPathExtension().lastPathComponent
                let parts = try PDFOps.split(document, mode: mode)
                return try parts.enumerated().map { index, part in
                    job.progress(Double(index + 1) / Double(parts.count))
                    return try save(part.document, in: job.outputFolder, name: "\(base) \(part.label)")
                }
            }
        }
    }
}
