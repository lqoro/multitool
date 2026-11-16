import KitCore
import SwiftUI
import Translation
import UniformTypeIdentifiers

enum Translator {
    static let batchSize = 30

    /// Translates `strings` in order, reporting 0...1 progress.
    static func translate(_ strings: [String], with session: TranslationSession, progress: (Double) -> Void) async throws -> [String] {
        var output: [String] = []
        output.reserveCapacity(strings.count)
        for start in stride(from: 0, to: strings.count, by: batchSize) {
            try Task.checkCancellation()
            let slice = Array(strings[start..<min(start + batchSize, strings.count)])
            let requests = slice.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
            let responses = try await session.translations(from: requests)
            var byIndex: [Int: String] = [:]
            for response in responses { if let id = response.clientIdentifier.flatMap(Int.init) { byIndex[id] = response.targetText } }
            output += slice.indices.map { byIndex[$0] ?? slice[$0] }
            progress(Double(output.count) / Double(max(strings.count, 1)))
        }
        return output
    }

    static func name(of language: Locale.Language) -> String {
        Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }
}

struct TranslateView: View {
    private enum Source {
        case text
        case document(LoadedDocument)
        case subtitles([URL])
    }

    @State private var source = Source.text
    @State private var input = ""
    @State private var output = ""
    @State private var translatedDocument: NSAttributedString?
    @State private var languages: [Locale.Language] = []
    @AppStorage("text.translate.from") private var fromID = ""
    @AppStorage("text.translate.to") private var toID = Locale.current.language.minimalIdentifier
    @State private var configuration: TranslationSession.Configuration?
    @State private var isRunning = false
    @State private var progress = 0.0
    @State private var status = ""
    @State private var error: String?
    @State private var saved: [URL] = []
    @State private var isLoading = false

    private var target: Locale.Language { Locale.Language(identifier: toID) }

    var body: some View {
        ToolLayout {
            HStack(spacing: Theme.spacing) {
                inputPane
                TextPane("Translation", text: .constant(output), editable: false, monospaced: false,
                         placeholder: isRunning ? status : "The translation appears here.")
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Languages") {
                    OptionRow("From") {
                        Picker("From", selection: $fromID) {
                            Text("Detect Language").tag("")
                            Divider()
                            ForEach(languages, id: \.minimalIdentifier) { Text(Translator.name(of: $0)).tag($0.minimalIdentifier) }
                        }
                        .frame(maxWidth: 160)
                    }
                    OptionRow("To") {
                        Picker("To", selection: $toID) {
                            if !languages.contains(where: { $0.minimalIdentifier == toID }) { Text(Translator.name(of: target)).tag(toID) }
                            ForEach(languages, id: \.minimalIdentifier) { Text(Translator.name(of: $0)).tag($0.minimalIdentifier) }
                        }
                        .frame(maxWidth: 160)
                    }
                    Button("Swap Languages", systemImage: "arrow.left.arrow.right") { swap() }
                        .controlSize(.small).disabled(fromID.isEmpty || isRunning)
                    OptionNote("Translation runs on this Mac. macOS may ask to download a language the first time.")
                }
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
                if !saved.isEmpty { ResultBanner(saved.count == 1 ? "Saved \(saved[0].lastPathComponent)" : "Saved \(saved.count) files", urls: saved) }
                actions
            }
        }
        .translationTask(configuration) { session in await perform(session) }
        .task { languages = await LanguageAvailability().supportedLanguages.sorted { Translator.name(of: $0) < Translator.name(of: $1) } }
    }

    // MARK: Input

    @ViewBuilder private var inputPane: some View {
        switch source {
        case .text:
            TextPane("Original", text: $input, monospaced: false, placeholder: "Type or paste text, or drop a document or subtitle files") {
                openButton
            }
            .fileDrop(perform: load)
        case .document(let document):
            TextPane(document.url.lastPathComponent, text: .constant(input), editable: false, monospaced: false) {
                clearButton
            }
            .fileDrop(perform: load)
        case .subtitles(let urls):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Subtitles").font(.headline)
                    Text("\(urls.count) files").foregroundStyle(.secondary)
                    Spacer()
                    clearButton
                }
                .controlSize(.small)
                List(urls, id: \.self) { Text($0.lastPathComponent).lineLimit(1).truncationMode(.middle) }
                    .listStyle(.inset).scrollContentBackground(.hidden)
                OptionNote("Only the words change. Cue numbers, timings, styling tags and notes are kept.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
            .fileDrop(perform: load)
        }
    }

    private var openButton: some View {
        HStack {
            if isLoading { ProgressView().controlSize(.small) }
            Button("Open…") { load(Files.pick(types: DocumentLoader.types)) }
        }
    }

    private var clearButton: some View {
        Button("Clear") {
            source = .text
            input = ""
            output = ""
            translatedDocument = nil
            saved = []
        }
        .disabled(isRunning)
    }

    private func load(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        error = nil
        saved = []
        output = ""
        translatedDocument = nil
        let subtitles = Files.expand(urls, types: DocumentLoader.subtitleTypes)
        if !subtitles.isEmpty, subtitles.count == Files.expand(urls, types: []).count {
            source = .subtitles(subtitles)
            return
        }
        guard let url = urls.first, Files.accepts(url, types: DocumentLoader.types) else {
            error = "\(urls[0].lastPathComponent) is not a document this tool can translate."
            return
        }
        isLoading = true
        Task {
            do {
                let document = try await DocumentInput.load(url)
                input = document.text
                source = document.attributed != nil || document.isPaged ? .document(document) : .text
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    // MARK: Translating

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isRunning { ProgressView(value: progress) }
            HStack {
                CopyButton(text: output).disabled(output.isEmpty || isRunning)
                Button("Save") { save() }.disabled(output.isEmpty || isRunning || isSubtitles)
                Spacer()
                Button("Translate", action: start)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning || !hasInput)
            }
        }
        .card()
    }

    private var isSubtitles: Bool { if case .subtitles = source { true } else { false } }

    private var hasInput: Bool {
        if case .subtitles(let urls) = source { return !urls.isEmpty }
        return !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func swap() {
        let previous = fromID
        fromID = toID
        toID = previous
        if case .text = source, !output.isEmpty {
            input = output
            output = ""
        }
    }

    private func start() {
        guard fromID != toID else {
            error = "Pick two different languages."
            return
        }
        error = nil
        saved = []
        let next = TranslationSession.Configuration(source: fromID.isEmpty ? nil : Locale.Language(identifier: fromID), target: target)
        if configuration == next {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }

    private func perform(_ session: TranslationSession) async {
        isRunning = true
        progress = 0
        status = "Translating…"
        do {
            switch source {
            case .text:
                let lines = PlainTranslation.lines(input)
                output = PlainTranslation.rebuild(lines, translations: try await Translator.translate(PlainTranslation.units(lines), with: session) { progress = $0 })
            case .document(let document):
                if let attributed = document.attributed {
                    let pieces = RichTranslation.pieces(in: attributed)
                    let translations = try await Translator.translate(pieces.map(\.text), with: session) { progress = $0 }
                    translatedDocument = RichTranslation.applying(translations, to: pieces, in: attributed)
                    output = translatedDocument?.string ?? ""
                } else {
                    let lines = PlainTranslation.lines(input)
                    output = PlainTranslation.rebuild(lines, translations: try await Translator.translate(PlainTranslation.units(lines), with: session) { progress = $0 })
                }
            case .subtitles(let urls):
                try await translateSubtitles(urls, with: session)
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isRunning = false
    }

    private func translateSubtitles(_ urls: [URL], with session: TranslationSession) async throws {
        let folder = try Output.runFolder(for: "Translate")
        var written: [URL] = []
        defer {
            saved = written
            if written.isEmpty { try? FileManager.default.removeItem(at: folder) }
        }
        for (index, url) in urls.enumerated() {
            status = "File \(index + 1) of \(urls.count)…"
            guard let data = try? Data(contentsOf: url), let text = DocumentLoader.decodeText(data) else {
                throw ToolError("\(url.lastPathComponent) could not be read.")
            }
            let layout = SubtitleText.layout(text)
            let translations = try await Translator.translate(SubtitleText.units(in: layout), with: session) { value in
                progress = (Double(index) + value) / Double(urls.count)
            }
            let result = SubtitleText.applying(translations, to: layout).text
            let destination = Output.url(for: url, in: folder, suffix: ".\(target.minimalIdentifier)")
            try result.write(to: destination, atomically: true, encoding: .utf8)
            written.append(destination)
            output = result
        }
        if AppSettings.shared.revealWhenDone { Output.reveal(written) }
    }

    private func save() {
        let suffix = " (\(target.minimalIdentifier))"
        do {
            if case .document(let document) = source, let translatedDocument, let type = DocumentLoader.documentType(forExtension: document.url.pathExtension) {
                let folder = try Output.runFolder(for: "Translate")
                let destination = Output.url(for: document.url, in: folder, suffix: suffix)
                let wrapper = try translatedDocument.fileWrapper(from: NSRange(location: 0, length: translatedDocument.length), documentAttributes: [.documentType: type])
                try wrapper.write(to: destination, options: .atomic, originalContentsURL: nil)
                saved = [destination]
                if AppSettings.shared.revealWhenDone { Output.reveal(saved) }
            } else {
                var name = "Translation"
                if case .document(let document) = source { name = document.url.deletingPathExtension().lastPathComponent }
                saved = [try TextFiles.save(output, toolName: "Translate", name: name + suffix)]
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
