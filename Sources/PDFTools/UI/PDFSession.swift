import SwiftUI
import PDFKit
import KitCore

/// State for tools that work on one open PDF: the document, and one export at a time.
@MainActor
final class PDFSession: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var document: PDFDocument?
    @Published var error: String?
    @Published private(set) var isWorking = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var saved: [URL] = []
    private var task: Task<Void, Never>?

    var baseName: String { url?.deletingPathExtension().lastPathComponent ?? "Document" }

    func load(_ url: URL) {
        do {
            document = try PDFOps.open(url)
            self.url = url
            error = nil
            saved = []
        } catch {
            self.error = error.localizedDescription
        }
    }

    func close() {
        guard !isWorking else { return }
        url = nil
        document = nil
        error = nil
        saved = []
    }

    func cancel() { task?.cancel() }

    /// Runs `work` off the main thread with a fresh run folder. `work` returns the files it wrote.
    func run(toolName: String, _ work: @escaping (URL, @escaping @Sendable (Double) -> Void) throws -> [URL]) {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        saved = []
        progress = 0
        task = Task {
            var folder: URL?
            do {
                let made = try Output.runFolder(for: toolName)
                folder = made
                let report: @Sendable (Double) -> Void = { value in Task { @MainActor in self.progress = value } }
                saved = try await offMain { try work(made, report) }
                if AppSettings.shared.revealWhenDone { Output.reveal(saved) }
            } catch is CancellationError {
                // Cancelled by the user: nothing to report.
            } catch {
                self.error = error.localizedDescription
            }
            // Leave no empty folder behind when nothing was saved.
            if let folder, (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                try? FileManager.default.removeItem(at: folder)
            }
            isWorking = false
        }
    }
}

/// Drop zone until a PDF is open, then the tool's main area and sidebar.
struct SingleDocumentView<Main: View, Sidebar: View>: View {
    @ObservedObject var session: PDFSession
    var prompt = "Drop a PDF"
    @ViewBuilder let main: (PDFDocument) -> Main
    @ViewBuilder let sidebar: (PDFDocument) -> Sidebar

    var body: some View {
        if let document = session.document {
            ToolLayout {
                main(document)
            } sidebar: {
                sidebar(document)
            }
        } else {
            VStack(spacing: Theme.spacing) {
                DropZone(types: [.pdf], allowsFolders: false, multiple: false, prompt: prompt, symbol: "doc.richtext") {
                    if let url = $0.first { session.load(url) }
                }
                if let error = session.error { ErrorBanner(error) }
            }
            .padding(Theme.spacing)
        }
    }
}

/// Bottom-of-sidebar card: the open file, the export button, progress and the outcome.
struct ExportCard: View {
    @ObservedObject var session: PDFSession
    let title: String
    var disabled = false
    var note: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url = session.url, let document = session.document {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text("\(document.pageCount) page\(document.pageCount == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Close") { session.close() }.controlSize(.small).disabled(session.isWorking)
                }
            }
            if let note { OptionNote(note) }
            if let error = session.error { ErrorBanner(error) }
            if !session.saved.isEmpty, !session.isWorking {
                ResultBanner(session.saved.count == 1 ? "Saved \(session.saved[0].lastPathComponent)" : "Saved \(session.saved.count) files", urls: session.saved)
            }
            HStack {
                if session.isWorking {
                    ProgressView(value: session.progress)
                    Button("Cancel") { session.cancel() }
                } else {
                    Spacer()
                    Button(title, action: action)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(disabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Writes `document` into `folder` as "<base><suffix>.pdf" and returns its URL.
func save(_ document: PDFDocument, in folder: URL, name: String, options: [PDFDocumentWriteOption: Any] = [:]) throws -> URL {
    let url = Output.uniqueURL(in: folder, name: name, ext: "pdf")
    try PDFOps.write(document, to: url, options: options)
    return url
}
