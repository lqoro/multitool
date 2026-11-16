import SwiftUI
import KitCore

struct UnicodeView: View {
    @State private var text = ""
    @State private var onlyProblems = false
    @State private var loadError: String?
    @State private var inspected: (entries: [UnicodeEntry], truncated: Bool) = ([], false)

    private var problems: [UnicodeEntry] { inspected.entries.filter { $0.problem != nil } }

    private var highlights: [HighlightTextView.Highlight] {
        problems.map { .init(range: $0.range, color: NSColor.systemRed.withAlphaComponent(0.45)) }
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                DevInputCard(title: "Text", text: $text, highlights: highlights, placeholder: "Paste text to inspect", loadError: $loadError)
                    .frame(height: 170)
                list
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Only show problems") { Toggle("Only show problems", isOn: $onlyProblems).toggleStyle(.switch) }
                    Label(problems.isEmpty ? "No hidden or look-alike characters" : "\(problems.count) hidden or look-alike",
                          systemImage: problems.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(problems.isEmpty ? .green : .red).font(.callout)
                    OptionNote("\(inspected.entries.count) characters. Hidden and look-alike ones are marked in red, in the list and in the text.")
                }
                OptionsPanel("Clean Up", subtitle: "Writes the result back into the text box") {
                    Button("Remove Hidden Characters") { text = UnicodeLogic.cleanUp(text, mode: .hidden) }
                    Button("Also Fix Look-alike Letters") { text = UnicodeLogic.cleanUp(text, mode: .hiddenAndLookalikes) }
                    OptionNote("Hidden: invisible and control characters are removed and unusual spaces become normal spaces. Undo with Cmd-Z in the text box.")
                }
                .disabled(problems.isEmpty)
                if let loadError { ErrorBanner(loadError) }
                Spacer(minLength: 0)
            }
        }
        .onChange(of: text, initial: true) { inspected = UnicodeLogic.inspect(text) }
    }

    private var list: some View {
        let shown = onlyProblems ? problems : inspected.entries
        return VStack(alignment: .leading, spacing: 6) {
            Text("Characters").font(.headline)
            if shown.isEmpty {
                Text(text.isEmpty ? "Paste some text above" : "Nothing to show").foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown) { entry in
                    HStack(spacing: 10) {
                        Text(entry.display).font(.system(.title3, design: .monospaced)).frame(width: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(entry.codePoint).font(.system(.callout, design: .monospaced).weight(.semibold))
                                Text(entry.name).font(.callout).lineLimit(1)
                            }
                            Text("\(entry.category) · UTF-8: \(entry.bytes)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let problem = entry.problem {
                            Text(problem.label).font(.caption.weight(.medium)).foregroundStyle(.red)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.red.opacity(0.12), in: Capsule())
                        }
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                if inspected.truncated { OptionNote("Showing the first \(UnicodeLogic.maxEntries.formatted()) characters.") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
