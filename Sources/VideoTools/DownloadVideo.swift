import SwiftUI
import KitCore

@MainActor
final class DownloadModel: ObservableObject {
    struct Item: Identifiable {
        enum Status {
            case waiting
            case running(Double)
            case done([URL])
            case failed(String)
        }
        let id = UUID()
        let url: URL
        var status: Status = .waiting
    }

    @Published var items: [Item] = []
    @Published private(set) var isRunning = false
    @Published private(set) var folder: URL?
    private var task: Task<Void, Never>?

    var outputs: [URL] {
        items.flatMap { item -> [URL] in
            if case .done(let urls) = item.status { return urls }
            return []
        }
    }

    func start(links: [URL], format: DownloadFormat, preferH264: Bool) {
        guard !isRunning, !links.isEmpty else { return }
        guard let ytdlp = Shell.which("yt-dlp") else { return }
        items = links.map { Item(url: $0) }
        isRunning = true
        folder = nil
        task = Task {
            defer { self.isRunning = false }
            let runFolder: URL
            do {
                runFolder = try Output.runFolder(for: "Download Video")
            } catch {
                for index in self.items.indices { self.items[index].status = .failed(error.localizedDescription) }
                return
            }
            self.folder = runFolder
            let ffmpegFolder = FFmpeg.ffmpegPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
            for index in self.items.indices {
                if Task.isCancelled { break }
                self.items[index].status = .running(0)
                let id = self.items[index].id
                let before = Set(self.allEntries(in: runFolder))
                let args = DownloadArgs.arguments(url: self.items[index].url, folder: runFolder, format: format, preferH264: preferH264, ffmpegFolder: ffmpegFolder)
                do {
                    let result = try await Shell.run(ytdlp, args) { line in
                        guard let value = DownloadArgs.parseProgress(line) else { return }
                        Task { @MainActor in self.update(id, to: .running(value)) }
                    }
                    let made = self.files(in: runFolder).filter { !before.contains($0) }
                    if result.succeeded, !made.isEmpty {
                        self.update(id, to: .done(made))
                    } else {
                        self.discardNewEntries(in: runFolder, since: before)
                        let message = DownloadArgs.errorMessage(result.stderr + "\n" + result.stdout)
                        self.update(id, to: .failed(message.isEmpty ? "The download failed." : message))
                    }
                } catch is CancellationError {
                    self.discardNewEntries(in: runFolder, since: before)
                    self.update(id, to: .waiting)
                } catch {
                    self.discardNewEntries(in: runFolder, since: before)
                    self.update(id, to: .failed(error.localizedDescription))
                }
            }
            if (try? FileManager.default.contentsOfDirectory(atPath: runFolder.path).isEmpty) == true {
                try? FileManager.default.removeItem(at: runFolder)
                self.folder = nil
            } else if AppSettings.shared.revealWhenDone {
                Output.reveal(self.outputs.isEmpty ? [runFolder] : self.outputs)
            }
        }
    }

    func cancel() { task?.cancel() }

    private func update(_ id: Item.ID, to status: Item.Status) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if case .running = status, case .done = items[index].status { return }
        items[index].status = status
    }

    /// Every entry in the folder, partial downloads and hidden files included.
    private func allEntries(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0) }
    }

    /// Deletes what this item left behind (including .part files) when it was cancelled or failed.
    private func discardNewEntries(in folder: URL, since before: Set<URL>) {
        for url in allEntries(in: folder) where !before.contains(url) { try? FileManager.default.removeItem(at: url) }
    }

    private func files(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && !$0.hasSuffix(".part") && !$0.hasSuffix(".ytdl") }
            .sorted().map { folder.appendingPathComponent($0) }
    }
}

struct DownloadVideoView: View {
    @StateObject private var model = DownloadModel()
    @State private var text = ""
    @State private var format = DownloadFormat.best
    @State private var preferH264 = true
    @State private var hasYTDLP = Shell.which("yt-dlp") != nil
    @State private var installing = false
    @State private var installError: String?

    private var links: [URL] { DownloadArgs.links(in: text) }

    var body: some View {
        FFmpegGate {
            ToolLayout {
                VStack(spacing: Theme.spacing) {
                    TextPane("Links", text: $text, placeholder: "Paste one or more video links, one per line")
                        .disabled(model.isRunning)
                    if !model.items.isEmpty { results }
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    OptionsPanel {
                        OptionRow("Format") {
                            Picker("Format", selection: $format) {
                                ForEach(DownloadFormat.allCases) { Text($0.title).tag($0) }
                            }.fixedSize()
                        }
                        if format != .audio {
                            OptionRow("Prefer H.264") { Toggle("Prefer H.264", isOn: $preferH264).toggleStyle(.switch) }
                            OptionNote("H.264 plays in QuickTime and on iPhone. Without it, the sharpest versions on some sites are VP9 or AV1.")
                        }
                        OptionNote("Only download videos you own or have permission to save.")
                    }
                    if !hasYTDLP { missingTool }
                    Spacer(minLength: 0)
                    actionCard
                }
            }
        }
    }

    private var missingTool: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("yt-dlp is not installed", systemImage: "shippingbox").font(.headline)
            OptionNote("Downloading uses the free yt-dlp tool. Install it with Homebrew (brew install yt-dlp).")
            HStack {
                if installing {
                    ProgressView().controlSize(.small)
                } else if Shell.which("brew") != nil {
                    Button("Install yt-dlp") { install() }
                }
                Button("Check Again") { hasYTDLP = Shell.which("yt-dlp") != nil }
            }
            .controlSize(.small)
            if let installError { ErrorBanner(installError) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Downloads").font(.headline)
            List(model.items) { item in
                HStack {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    Text(item.url.absoluteString).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    status(item.status)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: 220)
        .card()
    }

    @ViewBuilder private func status(_ status: DownloadModel.Item.Status) -> some View {
        switch status {
        case .waiting: Text("Waiting").font(.caption).foregroundStyle(.secondary)
        case .running(let value): ProgressView(value: value).frame(width: 90)
        case .done(let urls):
            Label(urls.first?.lastPathComponent ?? "Done", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green).lineLimit(1).frame(maxWidth: 200, alignment: .trailing)
        case .failed(let message):
            Label("Failed", systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(.red).help(message)
        }
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(statusLine).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            HStack {
                if let folder = model.folder, !model.isRunning {
                    Button("Show in Finder") { Output.reveal(model.outputs.isEmpty ? [folder] : model.outputs) }
                }
                Spacer()
                if model.isRunning {
                    Button("Cancel") { model.cancel() }
                } else {
                    Button("Download") { model.start(links: links, format: format, preferH264: preferH264) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(links.isEmpty || !hasYTDLP)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var statusLine: String {
        if model.isRunning { return "Downloading…" }
        let failed = model.items.filter { if case .failed = $0.status { true } else { false } }
        if !failed.isEmpty, case .failed(let message) = failed[0].status {
            return "\(failed.count) failed: \(message)"
        }
        if !model.outputs.isEmpty { return "Done. Saved in \(model.folder?.lastPathComponent ?? "Downloads")." }
        let count = links.count
        if count == 0 { return text.isEmpty ? "Paste a link to begin" : "No web links found" }
        return count == 1 ? "1 link ready" : "\(count) links ready"
    }

    private func install() {
        guard let brew = Shell.which("brew") else { return }
        installing = true
        installError = nil
        Task {
            do {
                let result = try await Shell.run(brew, ["install", "yt-dlp"])
                if !result.succeeded { installError = result.errorTail }
            } catch {
                installError = error.localizedDescription
            }
            installing = false
            hasYTDLP = Shell.which("yt-dlp") != nil
        }
    }
}
