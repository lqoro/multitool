import KitCore
import SwiftUI
import UniformTypeIdentifiers

enum TranscriptFormat: String, CaseIterable, Identifiable {
    case plain = "Plain Text", timestamped = "Text with Timestamps", srt = "Subtitles (SRT)"
    var id: String { rawValue }
    var fileExtension: String { self == .srt ? "srt" : "txt" }
    var nameSuffix: String { self == .timestamped ? " (timestamps)" : "" }

    func render(_ segments: [TranscriptSegment]) -> String {
        switch self {
        case .plain: Transcript.plainText(segments)
        case .timestamped: Transcript.timestampedText(segments)
        case .srt: Transcript.srt(segments)
        }
    }
}

struct TranscribeView: View {
    private static let types: [UTType] = [.audio, .movie, .audiovisualContent]
    @State private var file: URL?
    @State private var locales: [Locale] = []
    @AppStorage("text.transcribe.locale") private var localeID = Locale.current.identifier
    @State private var segments: [TranscriptSegment] = []
    @State private var status = ""
    @State private var error: String?
    @State private var saved: URL?
    @State private var task: Task<Void, Never>?

    private var isRunning: Bool { task != nil }

    var body: some View {
        ToolLayout {
            if let file {
                transcriptList(file)
            } else {
                DropZone(types: Self.types, allowsFolders: false, multiple: false, prompt: "Drop an audio or video file") { urls in
                    select(urls.first)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Language") {
                        Picker("Language", selection: $localeID) {
                            if locales.isEmpty { Text(Locale(identifier: localeID).displayName).tag(localeID) }
                            ForEach(locales, id: \.identifier) { Text($0.displayName).tag($0.identifier) }
                        }
                        .frame(maxWidth: 170)
                    }
                    OptionNote("Pick the language spoken in the recording. Speech is recognised on this Mac.")
                }
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
                if let saved { ResultBanner("Saved \(saved.lastPathComponent)", urls: [saved]) }
                actions
            }
        }
        .task { await loadLocales() }
    }

    private func transcriptList(_ file: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22)
                Text(file.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose Another…") { select(Files.pick(types: Self.types, multiple: false).first) }
                    .controlSize(.small).disabled(isRunning)
            }
            if segments.isEmpty {
                VStack(spacing: 8) {
                    if isRunning { ProgressView() }
                    Text(isRunning ? status : "Click Transcribe to start.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(segments.enumerated()), id: \.offset) { index, segment in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Timestamp.clock(segment.start)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                            Text(segment.text).textSelection(.enabled)
                        }
                        .id(index)
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .onChange(of: segments.count) { _, count in
                        if isRunning { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in if !isRunning { select(urls.first) } }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isRunning { Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            HStack {
                CopyButton(text: Transcript.plainText(segments)).disabled(segments.isEmpty || isRunning)
                Menu("Export") {
                    ForEach(TranscriptFormat.allCases) { format in Button(format.rawValue) { export(format) } }
                }
                .fixedSize()
                .disabled(segments.isEmpty || isRunning)
                Spacer()
                if isRunning {
                    Button("Cancel") { task?.cancel() }
                } else {
                    Button("Transcribe", action: start)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(file == nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func select(_ url: URL?) {
        guard let url, !isRunning else { return }
        guard Files.accepts(url, types: Self.types) else {
            error = "\(url.lastPathComponent) is not an audio or video file."
            return
        }
        file = url
        segments = []
        error = nil
        saved = nil
    }

    private func loadLocales() async {
        locales = await SpeechEngine.supportedLocales()
        guard !locales.isEmpty, !locales.contains(where: { $0.identifier == localeID }) else { return }
        let language = Locale.current.language.languageCode
        localeID = (locales.first { $0.language.languageCode == language } ?? locales[0]).identifier
    }

    private func start() {
        guard let file else { return }
        segments = []
        error = nil
        saved = nil
        status = "Starting…"
        let locale = Locale(identifier: localeID)
        task = Task {
            do {
                let words = try await SpeechEngine.transcribe(file, locale: locale) { status = $0 } onUpdate: { words in
                    segments = Transcript.group(words)
                }
                segments = Transcript.group(words)
            } catch is CancellationError {
                status = ""
            } catch {
                self.error = error.localizedDescription
            }
            task = nil
        }
    }

    private func export(_ format: TranscriptFormat) {
        guard let file else { return }
        do {
            let name = file.deletingPathExtension().lastPathComponent + format.nameSuffix
            saved = try TextFiles.save(format.render(segments), toolName: "Transcribe", name: name, ext: format.fileExtension)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
