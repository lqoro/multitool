import KitCore
import SwiftUI

enum DocumentAnswerer {
    static let contextPassages = 6
    static let fallbackPassages = 3
    static let suggestions = ["Summarize the key points", "What are the dates and deadlines?", "Who is involved?", "What are the amounts and numbers?"]

    struct Answer: Equatable {
        var text: String
        var pages: [Int]
        var usedModel: Bool
    }

    /// Without the model: the best-matching passages, quoted with their pages.
    static func passageAnswer(question: String, passages: [Passage]) -> Answer {
        let ranked = Retrieval.rank(query: question, passages: passages, limit: fallbackPassages).map(\.passage)
        guard !ranked.isEmpty else {
            return Answer(text: "Nothing in the document matches those words. Try other words, or use Find.", pages: [], usedModel: false)
        }
        let quoted = ranked.map { "p. \($0.page): “\($0.text)”" }.joined(separator: "\n\n")
        return Answer(text: "These passages match your question best:\n\n" + quoted, pages: orderedPages(ranked), usedModel: false)
    }

    static func modelAnswer(question: String, passages: [Passage], history: [Exchange], pageCount: Int) async throws -> Answer {
        let context = Retrieval.context(for: question, passages: passages, limit: contextPassages)
        let text = try await OnDeviceModel.respond(instructions: Retrieval.instructions, prompt: Retrieval.prompt(question: question, passages: context, history: history))
        let cited = Retrieval.citedPages(in: text, pageCount: pageCount)
        return Answer(text: text, pages: cited.isEmpty ? orderedPages(context) : cited, usedModel: true)
    }

    static func orderedPages(_ passages: [Passage]) -> [Int] {
        var pages: [Int] = []
        for passage in passages where !pages.contains(passage.page) { pages.append(passage.page) }
        return pages
    }
}

struct AskDocumentView: View {
    private struct Entry: Identifiable {
        let id = UUID()
        var question: String
        var answer: DocumentAnswerer.Answer?
        var failure: String?
    }

    @State private var document: LoadedDocument?
    @State private var passages: [Passage] = []
    @State private var entries: [Entry] = []
    @State private var question = ""
    @State private var findText = ""
    @State private var shownPage: Int?
    @State private var isBusy = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var modelStatus = OnDeviceModel.status

    var body: some View {
        ToolLayout {
            if let document {
                conversation(document)
            } else {
                DropZone(types: DocumentLoader.types, allowsFolders: false, multiple: false, prompt: "Drop a PDF or document") { urls in
                    if let url = urls.first { open(url) }
                }
                .overlay { if isBusy { ProgressView() } }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                if let document { info(document) }
                if !passages.isEmpty { findPanel }
                if let shownPage, let document { pagePanel(shownPage, document) }
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
            }
        }
    }

    // MARK: Conversation

    private func conversation(_ document: LoadedDocument) -> some View {
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if entries.isEmpty { suggestionList }
                        ForEach(entries) { entry in entryView(entry).id(entry.id) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
                .onChange(of: entries.count) { if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            HStack {
                TextField("Ask a question about \(document.url.lastPathComponent)", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { ask(question) }
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { task?.cancel() }
                } else {
                    Button("Ask") { ask(question) }
                        .buttonStyle(.borderedProminent)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in if let url = urls.first { open(url) } }
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try asking").font(.headline)
            ForEach(DocumentAnswerer.suggestions, id: \.self) { suggestion in
                Button(suggestion) { ask(suggestion) }.buttonStyle(.bordered)
            }
        }
    }

    private func entryView(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.question).font(.headline)
            if let answer = entry.answer {
                Text(answer.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !answer.pages.isEmpty {
                    HStack(spacing: 6) {
                        Text("Pages").font(.caption).foregroundStyle(.secondary)
                        ForEach(answer.pages, id: \.self) { page in
                            Button("p. \(page)") { shownPage = page }.controlSize(.small)
                        }
                        Spacer()
                        CopyButton(text: answer.text).controlSize(.small)
                    }
                }
            } else if let failure = entry.failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Sidebar

    private func info(_ document: LoadedDocument) -> some View {
        OptionsPanel(document.url.lastPathComponent, subtitle: document.isPaged ? "\(document.pages.count) pages" : nil) {
            if case .unavailable(let reason) = modelStatus {
                OptionNote("\(reason) Answers show the passages that match your question best, with their pages.")
            } else {
                OptionNote("Answers come from Apple's on-device model, using the passages that match each question.")
            }
            if !document.pagesWithoutText.isEmpty {
                OptionNote("\(document.pagesWithoutText.count) pages have no text layer.")
                Button("Recognize Scanned Pages") { recognizeScans(document) }.disabled(isBusy)
            }
            HStack {
                if isBusy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Open Another…") { if let url = Files.pick(types: DocumentLoader.types, multiple: false).first { open(url) } }
            }
            .controlSize(.small)
        }
    }

    private var findPanel: some View {
        let matches = Retrieval.find(findText, in: passages)
        return VStack(alignment: .leading, spacing: 6) {
            TextField("Find in document", text: $findText).textFieldStyle(.roundedBorder)
            if !findText.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(matches.isEmpty ? "No matches" : "\(matches.count) passages").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(matches.prefix(50)) { passage in
                            Button { shownPage = passage.page } label: {
                                Text("p. \(passage.page): \(passage.text)").lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 140)
            }
        }
        .card()
    }

    private func pagePanel(_ page: Int, _ document: LoadedDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Page \(page)").font(.headline)
                Spacer()
                Button("Close") { shownPage = nil }.controlSize(.small)
            }
            ScrollView {
                Text(document.pages.indices.contains(page - 1) ? document.pages[page - 1] : "")
                    .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: 260)
        .card()
    }

    // MARK: Actions

    private func open(_ url: URL) {
        guard Files.accepts(url, types: DocumentLoader.types) else {
            error = "\(url.lastPathComponent) is not a document this tool can read."
            return
        }
        task?.cancel()
        isBusy = true
        error = nil
        Task {
            do {
                let loaded = try await DocumentInput.load(url, recognizeScans: false)
                guard loaded.text.contains(where: \.isLetter) || !loaded.pagesWithoutText.isEmpty else {
                    throw ToolError("No text was found in \(url.lastPathComponent).")
                }
                setDocument(loaded)
                entries = []
                shownPage = nil
                modelStatus = OnDeviceModel.status
            } catch {
                self.error = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func setDocument(_ loaded: LoadedDocument) {
        document = loaded
        passages = Retrieval.passages(pages: loaded.pages)
    }

    private func recognizeScans(_ current: LoadedDocument) {
        isBusy = true
        Task {
            do {
                setDocument(try await DocumentInput.recognizeScannedPages(current))
            } catch {
                self.error = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func ask(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, task == nil, let document else { return }
        question = ""
        let entry = Entry(question: trimmed)
        entries.append(entry)
        let history = entries.compactMap { item in item.answer.map { Exchange(question: item.question, answer: $0.text) } }
        let passages = passages
        modelStatus = OnDeviceModel.status
        let useModel = modelStatus.isAvailable
        task = Task {
            var result = entry
            do {
                result.answer = useModel
                    ? try await DocumentAnswerer.modelAnswer(question: trimmed, passages: passages, history: history, pageCount: document.pages.count)
                    : DocumentAnswerer.passageAnswer(question: trimmed, passages: passages)
            } catch is CancellationError {
                result.failure = "Stopped."
            } catch {
                result.failure = error.localizedDescription
            }
            if let index = entries.firstIndex(where: { $0.id == entry.id }) { entries[index] = result }
            task = nil
        }
    }
}
