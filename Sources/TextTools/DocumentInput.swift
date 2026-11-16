import AVFoundation
import KitCore
import Speech
import SwiftUI
import UniformTypeIdentifiers

enum DocumentInput {
    /// Reads a document and recognises any PDF pages that have no text layer.
    @MainActor
    static func load(_ url: URL, recognizeScans: Bool = true) async throws -> LoadedDocument {
        let document = try DocumentLoader.load(url)
        return recognizeScans ? try await recognizeScannedPages(document) : document
    }

    /// The text of a document, or an error when there is none.
    @MainActor
    static func text(of url: URL) async throws -> String {
        let text = try await load(url).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ToolError("No text was found in \(url.lastPathComponent).") }
        return text
    }

    @MainActor
    static func recognizeScannedPages(_ document: LoadedDocument) async throws -> LoadedDocument {
        guard document.isPaged, !document.pagesWithoutText.isEmpty else { return document }
        let recognized = try await recognize(pages: document.pagesWithoutText, of: document.url)
        var result = document
        for (index, text) in recognized { result.pages[index] = DocumentLoader.unwrapLines(text) }
        result.pagesWithoutText = []
        return result
    }

    /// Runs off the main actor (nonisolated async), so the UI stays responsive and cancellation works.
    private static func recognize(pages: [Int], of url: URL) async throws -> [Int: String] {
        let pdf = try OCR.openPDF(url)
        var result: [Int: String] = [:]
        for index in pages {
            try Task.checkCancellation()
            if let page = pdf.page(at: index) { result[index] = try OCR.recognize(page) }
        }
        return result
    }
}

/// Editable text pane that also takes a dropped or opened document.
struct DocumentTextPane: View {
    let title: String
    @Binding var text: String
    @Binding var error: String?
    var placeholder = "Type or paste text, or drop a document"
    var types: [UTType] = DocumentLoader.types
    var onLoaded: (URL) -> Void = { _ in }
    @State private var isLoading = false

    var body: some View {
        TextPane(title, text: $text, monospaced: false, placeholder: placeholder) {
            if isLoading { ProgressView().controlSize(.small) }
            Button("Open…") {
                if let url = Files.pick(types: types, multiple: false).first { load(url) }
            }
        }
        .fileDrop { urls in if let url = urls.first { load(url) } }
    }

    private func load(_ url: URL) {
        guard Files.accepts(url, types: types) else {
            error = "\(url.lastPathComponent) is not a document this tool can read."
            return
        }
        isLoading = true
        error = nil
        Task {
            do {
                text = try await DocumentInput.text(of: url)
                onLoaded(url)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }
}

enum Permissions {
    /// macOS terminates an app that asks for a protected resource without the usage text in its
    /// Info.plist, so check first and fail with a message instead.
    static func requireUsageDescription(_ key: String, for what: String) throws {
        guard Bundle.main.object(forInfoDictionaryKey: key) != nil else {
            throw ToolError("This build cannot ask for \(what) access because its Info.plist has no \(key).")
        }
    }

    static func requireSpeechRecognition() async throws {
        try requireUsageDescription("NSSpeechRecognitionUsageDescription", for: "speech recognition")
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw ToolError("Speech recognition is off. Turn it on in System Settings › Privacy & Security › Speech Recognition.")
        }
    }
}

extension Locale {
    /// "French (Canada)" for the user's own language.
    var displayName: String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}
