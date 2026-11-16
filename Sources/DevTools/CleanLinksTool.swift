import SwiftUI
import KitCore

struct CleanLinksView: View {
    @State private var input = ""
    @State private var loadError: String?
    @State private var clipboardMessage: String?
    @ObservedObject private var cleaner = ClipboardCleaner.shared

    private var results: [CleanedLink] { CleanLinksLogic.clean(lines: input) }

    var body: some View {
        ToolLayout {
            HStack(spacing: Theme.spacing) {
                DevInputCard(title: "Links", text: $input, placeholder: "Paste one link or a list, one per line", loadError: $loadError)
                resultsCard
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Clipboard") {
                    Button("Clean Clipboard") {
                        clipboardMessage = cleaner.cleanNow() ? "Clipboard cleaned." : "Nothing to clean: the clipboard has no tracked links."
                    }
                    OptionRow("Clean links when I copy") { Toggle("Clean links when I copy", isOn: $cleaner.isEnabled).toggleStyle(.switch) }
                    OptionNote("While Multitool is running, copied text that is only links is swapped for the clean version. Anything else you copy is left alone.")
                    if let clipboardMessage { OptionNote(clipboardMessage) }
                }
                summary
                Spacer(minLength: 0)
            }
        }
    }

    private var summary: some View {
        let removed = results.reduce(0) { $0 + $1.removed.count }
        return OptionsPanel("Summary") {
            Text("\(results.filter(\.isLink).count) links, \(removed) tracker\(removed == 1 ? "" : "s") removed")
                .font(.callout)
            if results.contains(where: { !$0.isLink }) { OptionNote("Lines that are not http or https links are passed through unchanged.") }
        }
    }

    private var resultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Clean links").font(.headline)
                Spacer()
                CopyButton("Copy", text: results.map(\.cleaned).joined(separator: "\n")).controlSize(.small).disabled(results.isEmpty)
            }
            if results.isEmpty {
                Text("Cleaned links appear here").foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(results) { link in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.cleaned).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .foregroundStyle(link.isLink ? .primary : .secondary)
                                if link.unwrapped {
                                    Label("Redirect unwrapped", systemImage: "arrow.uturn.right").font(.caption).foregroundStyle(.blue)
                                }
                                if !link.removed.isEmpty {
                                    Text("Removed: " + link.removed.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                } else if link.isLink && !link.unwrapped {
                                    Text("Already clean").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
