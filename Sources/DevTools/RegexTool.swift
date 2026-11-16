import SwiftUI
import KitCore

struct RegexView: View {
    @State private var pattern = ""
    @State private var flags = RegexFlags()
    @State private var text = ""
    @State private var replacement = ""
    @State private var outcome = RegexOutcome()
    @State private var loadError: String?

    private struct Inputs: Equatable {
        let pattern: String, flags: RegexFlags, text: String, replacement: String
    }

    private var highlights: [HighlightTextView.Highlight] {
        outcome.matches.enumerated().map { index, match in
            .init(range: match.range, color: (index % 2 == 0 ? NSColor.systemYellow : NSColor.systemOrange).withAlphaComponent(0.45))
        }
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                patternBar
                DevInputCard(title: "Text to search", text: $text, highlights: highlights,
                             placeholder: "Paste text or open a file", loadError: $loadError)
                if !replacement.isEmpty, let replaced = outcome.replaced {
                    TextPane("Replace preview", text: .constant(replaced), editable: false)
                        .frame(height: 150)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Flags") {
                    OptionRow("Ignore case (i)") { Toggle("i", isOn: $flags.ignoreCase).toggleStyle(.switch) }
                    OptionRow("Multiline (m)") { Toggle("m", isOn: $flags.multiline).toggleStyle(.switch) }
                    OptionRow("Dot matches newline (s)") { Toggle("s", isOn: $flags.dotMatchesNewline).toggleStyle(.switch) }
                    OptionRow("Extended (x)") { Toggle("x", isOn: $flags.extended).toggleStyle(.switch) }
                }
                OptionsPanel("Replace", subtitle: "$1, ${name}, $0, $$ and \\n") {
                    TextField("Replacement", text: $replacement).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    HStack {
                        CopyButton("Copy Result", text: outcome.replaced ?? text).disabled(replacement.isEmpty)
                        CopyButton("Copy Matches", text: RegexLogic.matchList(outcome.matches)).disabled(outcome.matches.isEmpty)
                    }
                    .controlSize(.small)
                }
                matchList
            }
        }
        .task(id: Inputs(pattern: pattern, flags: flags, text: text, replacement: replacement)) { await recompute() }
    }

    private var patternBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("/").font(.system(.title3, design: .monospaced)).foregroundStyle(.secondary)
                TextField("pattern", text: $pattern).textFieldStyle(.plain).font(.system(.title3, design: .monospaced))
                    .autocorrectionDisabled()
                Text("/" + flagLetters).font(.system(.title3, design: .monospaced)).foregroundStyle(.secondary)
            }
            if let error = outcome.patternError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
            } else if outcome.timedOut {
                Label("Stopped after \(Int(RegexLogic.timeLimit)) seconds. Look for nested quantifiers like (a+)+. Showing the matches found so far.",
                      systemImage: "hourglass").font(.callout).foregroundStyle(.orange)
            } else if !pattern.isEmpty {
                Text("\(outcome.totalMatches) match\(outcome.totalMatches == 1 ? "" : "es")").font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var flagLetters: String {
        (flags.ignoreCase ? "i" : "") + (flags.multiline ? "m" : "") + (flags.dotMatchesNewline ? "s" : "") + (flags.extended ? "x" : "")
    }

    private var matchList: some View {
        DevCard(title: "Matches") {
            if outcome.matches.isEmpty {
                OptionNote(pattern.isEmpty ? "Type a pattern to begin." : "No matches.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(outcome.matches.prefix(200)) { match in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(match.index). \(match.text.isEmpty ? "(empty)" : match.text)")
                                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                ForEach(match.groups) { group in
                                    Text("  \(group.name ?? "$\(group.number)"): \(group.text ?? "(no match)")")
                                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                        if outcome.matches.count > 200 { OptionNote("Showing the first 200 of \(outcome.totalMatches).") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func recompute() async {
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !Task.isCancelled else { return }
        let (p, f, t, r) = (pattern, flags, text, replacement)
        let computed = await Task.detached(priority: .userInitiated) {
            RegexLogic.run(pattern: p, flags: f, text: t, replacement: r.isEmpty ? nil : r)
        }.value
        if !Task.isCancelled { outcome = computed }
    }
}
