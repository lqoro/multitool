import CoreGraphics
import KitCore
import SwiftUI

enum ScreenCapture {
    static let tool = "/usr/sbin/screencapture"

    /// `-i` interactive selection, `-x` no sound, `-r` no shadow/metadata.
    static func arguments(output: URL) -> [String] { ["-i", "-x", "-r", output.path] }

    /// Lets the user drag a box on screen. Returns nil when they press Escape.
    static func captureSelection() async throws -> URL? {
        guard FileManager.default.isExecutableFile(atPath: tool) else { throw ToolError("The macOS screenshot tool is missing.") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString).png")
        let result = try await Shell.run(tool, arguments(output: url))
        guard FileManager.default.fileExists(atPath: url.path) else {
            if result.succeeded { return nil }
            throw ToolError(result.errorTail.isEmpty ? "The screen could not be captured." : result.errorTail)
        }
        return url
    }
}

struct CaptureTextView: View {
    private struct Capture: Identifiable, Codable, Equatable {
        var id = UUID()
        var date: Date
        var text: String
    }

    private static let historyLimit = 30
    @AppStorage("text.capture.autocopy") private var autoCopy = true
    @AppStorage("text.capture.history") private var historyData = Data()
    @State private var text = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var saved: URL?
    @State private var copied = false

    private var history: [Capture] { (try? JSONDecoder().decode([Capture].self, from: historyData)) ?? [] }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                HStack {
                    Button { capture() } label: { Label("Capture Text from Screen", systemImage: "text.viewfinder") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut("2", modifiers: [.command, .shift])
                    Button("Open Image…") { openImage() }.controlSize(.large)
                    if isWorking { ProgressView().controlSize(.small) }
                    Spacer()
                    if copied { Label("Copied", systemImage: "checkmark").foregroundStyle(.green) }
                }
                .disabled(isWorking)
                TextPane("Text", text: $text, editable: true, monospaced: false,
                         placeholder: "Drag a box around any text on screen. Press ⇧⌘2 while this window is active.")
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Copy text automatically") { Toggle("Copy", isOn: $autoCopy).toggleStyle(.switch) }
                    if !CGPreflightScreenCaptureAccess() {
                        OptionNote("macOS asks for Screen Recording access the first time. Turn it on in System Settings › Privacy & Security › Screen Recording, then try again.")
                    }
                }
                historyPanel
                if let error { ErrorBanner(error) }
                if let saved { ResultBanner("Saved \(saved.lastPathComponent)", urls: [saved]) }
                HStack {
                    Spacer()
                    Button("Save as Text") { save() }.disabled(text.isEmpty)
                }
            }
        }
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Button("Clear") { historyData = Data() }.controlSize(.small).disabled(history.isEmpty)
            }
            if history.isEmpty {
                OptionNote("Earlier captures appear here.")
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(history) { item in
                        Button { text = item.text } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                Text(item.date, style: .relative).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(6)
                            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private func capture() {
        run {
            guard let url = try await ScreenCapture.captureSelection() else { return nil }
            defer { try? FileManager.default.removeItem(at: url) }
            return try await OCR.text(of: url)
        }
    }

    private func openImage() {
        guard let url = Files.pick(types: OCR.fileTypes, multiple: false).first else { return }
        run { try await OCR.text(of: url) }
    }

    private func run(_ work: @escaping () async throws -> String?) {
        isWorking = true
        error = nil
        saved = nil
        copied = false
        Task {
            do {
                if let result = try await work() {
                    let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        error = "No text was found in that area."
                    } else {
                        text = trimmed
                        remember(trimmed)
                        if autoCopy {
                            Output.copy(trimmed)
                            copied = true
                        }
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func remember(_ text: String) {
        let updated = Array(([Capture(date: Date(), text: text)] + history.filter { $0.text != text }).prefix(Self.historyLimit))
        historyData = (try? JSONEncoder().encode(updated)) ?? historyData
    }

    private func save() {
        do {
            saved = try TextFiles.save(text, toolName: "Capture Text", name: "Captured text")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
