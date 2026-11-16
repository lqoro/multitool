import SwiftUI
import KitCore

struct PowerPointToPDFView: View {
    static let engines: [OfficeEngine] = [.keynote, .libreOffice]
    @State private var engine: OfficeEngine = OfficeEngine.available(from: engines).first ?? .keynote
    @State private var notes = false

    private var hasEngine: Bool { !OfficeEngine.available(from: Self.engines).isEmpty }

    var body: some View {
        BatchToolView(toolName: "PowerPoint to PDF", accepts: fileTypes(["pptx", "ppt", "pps", "ppsx", "key", "odp"]), actionTitle: "Convert", dropPrompt: "Drop presentations here", canRun: hasEngine) {
            OptionsPanel {
                if hasEngine {
                    EnginePicker(engines: Self.engines, selection: $engine)
                    OptionRow("Include presenter notes") { Toggle("", isOn: $notes) }
                } else {
                    OptionNote("This tool needs Keynote (free from the App Store) or LibreOffice. Neither was found on this Mac. Install one, then reopen this tool.")
                }
            }
        } process: { [engine, notes] job in
            [try await OfficeEngine.convert(job.input, engine: engine, notes: notes, in: job.outputFolder)]
        }
    }
}
