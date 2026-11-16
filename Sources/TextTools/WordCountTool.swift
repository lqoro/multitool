import KitCore
import SwiftUI

struct WordCountView: View {
    @State private var text = ""
    @State private var stats = TextStatistics("")
    @State private var error: String?

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                headline
                DocumentTextPane(title: "Text", text: $text, error: $error, placeholder: "Type or paste text, or drop a document")
                if let error { ErrorBanner(error) }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Details") {
                    row("Characters (no spaces)", stats.charactersWithoutSpaces)
                    row("Paragraphs", stats.paragraphs)
                    row("Lines", stats.lines)
                    row("Unique words", stats.uniqueWords)
                    OptionRow("Average word length") { Text(String(format: "%.1f", stats.averageWordLength)).monospacedDigit() }
                    OptionRow("Size") { Text(Files.formatBytes(Int64(stats.bytes))).monospacedDigit() }
                    OptionRow("Speaking time") { Text(TextStatistics.formatDuration(stats.speakingSeconds)) }
                }
                OptionsPanel("Most used") {
                    if stats.topWords.isEmpty {
                        OptionNote("Your most repeated words show here, without filler words.")
                    } else {
                        ForEach(stats.topWords, id: \.word) { item in row(item.word, item.count) }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    CopyButton("Copy Stats", text: stats.report).disabled(text.isEmpty)
                }
            }
        }
        .task(id: text) {
            // Long texts are counted after a short pause in typing so input stays smooth.
            if text.count > 20_000 { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            stats = TextStatistics(text)
        }
    }

    private var headline: some View {
        HStack(spacing: Theme.spacing) {
            metric("Words", "\(stats.words)")
            metric("Characters", "\(stats.characters)")
            metric("Sentences", "\(stats.sentences)")
            metric("Reading time", TextStatistics.formatDuration(stats.readingSeconds))
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func row(_ label: String, _ value: Int) -> some View {
        OptionRow(label) { Text("\(value)").monospacedDigit() }
    }
}
