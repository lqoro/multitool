import KitCore
import SwiftUI

struct SummarizeView: View {
    @State private var input = ""
    @State private var summary = ""
    @State private var sourceName = "Summary"
    @AppStorage("text.summarize.length") private var length = SummaryLength.medium
    @AppStorage("text.summarize.style") private var style = SummaryStyle.paragraph
    @State private var status = ""
    @State private var error: String?
    @State private var saved: URL?
    @State private var task: Task<Void, Never>?
    @State private var modelStatus = OnDeviceModel.status

    private var isRunning: Bool { task != nil }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                DocumentTextPane(title: "Text", text: $input, error: $error) { url in
                    sourceName = url.deletingPathExtension().lastPathComponent + " summary"
                }
                TextPane("Summary", text: $summary, editable: false, monospaced: false,
                         placeholder: isRunning ? status : "The summary appears here.")
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Length") {
                        Picker("Length", selection: $length) { ForEach(SummaryLength.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).frame(maxWidth: 170)
                    }
                    OptionRow("Style") {
                        Picker("Style", selection: $style) { ForEach(SummaryStyle.allCases) { Text($0.rawValue).tag($0) } }
                            .frame(maxWidth: 140)
                    }
                    if case .unavailable(let reason) = modelStatus {
                        OptionNote("\(reason) Until then, the summary is made by picking the text's most telling sentences.")
                    } else {
                        OptionNote("Written by Apple's on-device model. Nothing leaves this Mac.")
                    }
                }
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
                if let saved { ResultBanner("Saved \(saved.lastPathComponent)", urls: [saved]) }
                HStack {
                    Button("Save") { save() }.disabled(summary.isEmpty || isRunning)
                    Spacer()
                    if isRunning {
                        Button("Cancel") { task?.cancel() }
                    } else {
                        Button("Summarize", action: run)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .card()
            }
        }
    }

    private func run() {
        let text = input
        error = nil
        saved = nil
        summary = ""
        modelStatus = OnDeviceModel.status
        guard Tokenizer.sentences(text).count > 1 || modelStatus.isAvailable else {
            error = "Add more text. There is only one sentence to work with."
            return
        }
        let length = length, style = style
        task = Task {
            do {
                if modelStatus.isAvailable {
                    summary = try await ModelSummarizer.summarize(text, length: length, style: style) { message in
                        Task { @MainActor in status = message }
                    }
                } else {
                    status = "Summarizing…"
                    summary = ExtractiveSummarizer.summarize(text, length: length, style: style)
                }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            task = nil
        }
    }

    private func save() {
        do {
            saved = try TextFiles.save(summary, toolName: "Summarize", name: sourceName)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
