import SwiftUI
import KitCore
import UniformTypeIdentifiers

struct JSONFormatterView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case pretty = "Pretty", minify = "Minify"
        var id: String { rawValue }
    }

    @State private var input = ""
    @State private var mode = Mode.pretty
    @State private var indent = JSONIndent.two
    @State private var sortKeys = false
    @State private var loadError: String?
    @State private var saveMessage: String?

    private var result: Result<String, JSONError>? {
        input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil
            : JSONFormatter.format(input, style: mode == .pretty ? .pretty(indent) : .minified, sortKeys: sortKeys)
    }

    private var errorHighlight: [HighlightTextView.Highlight] {
        guard case .failure(let error)? = result else { return [] }
        var range = TextPosition.range(line: error.line, column: error.column, in: input)
        if range.length == 0, range.location > 0 { range = NSRange(location: range.location - 1, length: 1) }
        return [.init(range: range, color: NSColor.systemRed.withAlphaComponent(0.4))]
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                DevInputCard(title: "JSON", text: $input, highlights: errorHighlight,
                             placeholder: "Paste JSON or open a .json file", fileTypes: [.json, .text], loadError: $loadError)
                outputPane
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Format", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if mode == .pretty {
                        OptionRow("Indent") {
                            Picker("Indent", selection: $indent) { ForEach(JSONIndent.allCases) { Text($0.rawValue).tag($0) } }
                        }
                    }
                    OptionRow("Sort keys") { Toggle("Sort keys", isOn: $sortKeys).toggleStyle(.switch) }
                    OptionNote("Keys keep their order unless sorted. Numbers keep their exact digits.")
                }
                status
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var outputPane: some View {
        switch result {
        case .success(let text)?:
            TextPane("Result", text: .constant(text), editable: false) {
                Button("Save…") { save(text) }
            }
        default:
            TextPane("Result", text: .constant(""), editable: false, placeholder: "The formatted JSON appears here")
        }
    }

    @ViewBuilder private var status: some View {
        if let loadError { ErrorBanner(loadError) }
        switch result {
        case .failure(let error)?:
            ErrorBanner("Line \(error.line), column \(error.column): \(error.message)")
        case .success?:
            Label("Valid JSON", systemImage: "checkmark.circle.fill").foregroundStyle(.green).frame(maxWidth: .infinity, alignment: .leading).card(padding: 10)
        case nil:
            EmptyView()
        }
        if let saveMessage { OptionNote(saveMessage) }
    }

    private func save(_ text: String) {
        do {
            if let url = try DevFiles.save(Data(text.utf8), suggestedName: "formatted.json", type: .json) {
                saveMessage = "Saved \(url.lastPathComponent)."
            }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
