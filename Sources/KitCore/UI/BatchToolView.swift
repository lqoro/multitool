import SwiftUI
import UniformTypeIdentifiers

/// One unit of work handed to a batch tool's `process` closure.
public struct BatchJob: Sendable {
    /// The file to process.
    public let input: URL
    /// The dated run folder. Write results here (use `Output.url(for:in:suffix:ext:)`).
    public let outputFolder: URL
    /// Report 0...1 progress for this file.
    public let progress: @Sendable (Double) -> Void
}

public struct BatchItem: Identifiable {
    public enum Status {
        case waiting
        case running(Double)
        case done([URL])
        case failed(String)
    }

    public let id = UUID()
    public let url: URL
    public var status: Status = .waiting
    /// Input size, read once when the item is created.
    public let size: Int64
    /// Combined size of the outputs, computed once when the item finishes.
    public var outputBytes: Int64 = 0

    public init(url: URL) {
        self.url = url
        self.size = Files.size(url)
    }
}

/// Lets `deinit` (which is not main-actor isolated) cancel the running task.
private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    func set(_ new: Task<Void, Never>?) { lock.lock(); task = new; lock.unlock() }
    func cancel() { lock.lock(); let t = task; lock.unlock(); t?.cancel() }
}

/// State behind `BatchToolView`. Create one with `@StateObject` when a tool needs to look at the
/// file list itself (for a preview of the first file, for instance); otherwise let the view own it.
@MainActor
public final class BatchModel: ObservableObject {
    @Published public var items: [BatchItem] = []
    @Published public private(set) var isRunning = false
    @Published public private(set) var outputs: [URL] = []
    @Published public private(set) var outputFolder: URL?
    @Published public var selection: BatchItem.ID?
    private let taskBox = TaskBox()
    private var expandTask: Task<Void, Never>?

    public init() {}

    deinit {
        taskBox.cancel()
        expandTask?.cancel()
    }

    public var urls: [URL] { items.map(\.url) }
    public var selectedURL: URL? { items.first { $0.id == selection }?.url ?? items.first?.url }
    public var doneCount: Int { items.filter { if case .done = $0.status { true } else { false } }.count }
    public var failedCount: Int { items.filter { if case .failed = $0.status { true } else { false } }.count }

    /// Expands folders and filters by type off the main thread, then adds the result.
    public func addExpanding(_ urls: [URL], types: [UTType]) {
        guard !isRunning else { return }
        let previous = expandTask
        expandTask = Task { [weak self] in
            await previous?.value
            let expanded = await Task.detached(priority: .userInitiated) { Files.expand(urls, types: types) }.value
            guard !Task.isCancelled else { return }
            self?.add(expanded)
        }
    }

    public func add(_ urls: [URL]) {
        guard !isRunning else { return }
        let existing = Set(items.map { $0.url.standardizedFileURL.path })
        items.append(contentsOf: urls.filter { !existing.contains($0.standardizedFileURL.path) }.map { BatchItem(url: $0) })
    }

    public func clear() {
        guard !isRunning else { return }
        items = []
        outputs = []
        outputFolder = nil
    }

    public func cancel() { taskBox.cancel() }

    /// Stops any running job and pending file scan (call when the view goes away).
    public func stop() {
        taskBox.cancel()
        expandTask?.cancel()
    }

    /// Processes files one after another, each through `process`.
    public func runEach(toolName: String, process: @escaping (BatchJob) async throws -> [URL]) {
        let snapshot = items   // the list cannot change while running; work from a copy anyway
        start(toolName: toolName) { [weak self] folder in
            for item in snapshot {
                guard let self, !Task.isCancelled else { break }
                let id = item.id
                self.setStatus(.running(0), for: id)
                let job = BatchJob(input: item.url, outputFolder: folder) { [weak self] value in
                    Task { @MainActor in
                        if case .running = self?.status(of: id) { self?.setStatus(.running(value), for: id) }
                    }
                }
                let before = await Self.listing(of: folder)
                do {
                    let made = try await process(job)
                    await self.finish(id, made: made)
                } catch is CancellationError {
                    self.setStatus(.waiting, for: id)
                    await Self.discardNewEntries(in: folder, since: before)
                } catch {
                    self.setStatus(.failed(error.localizedDescription), for: id)
                    await Self.discardNewEntries(in: folder, since: before)
                }
            }
        }
    }

    /// Processes every file in one call (merge-style tools).
    public func runAll(toolName: String, process: @escaping ([URL], URL, @escaping @Sendable (Double) -> Void) async throws -> [URL]) {
        let ids = items.map(\.id)
        let inputs = urls
        start(toolName: toolName) { [weak self] folder in
            guard let self else { return }
            ids.forEach { self.setStatus(.running(0), for: $0) }
            let before = await Self.listing(of: folder)
            do {
                let made = try await process(inputs, folder) { [weak self] value in
                    Task { @MainActor in
                        guard let self else { return }
                        for id in ids { if case .running = self.status(of: id) { self.setStatus(.running(value), for: id) } }
                    }
                }
                let bytes = await Self.totalSize(of: made)
                for id in ids { self.setStatus(.done(made), for: id, outputBytes: bytes) }
                self.outputs = made
            } catch is CancellationError {
                ids.forEach { self.setStatus(.waiting, for: $0) }
                await Self.discardNewEntries(in: folder, since: before)
            } catch {
                ids.forEach { self.setStatus(.failed(error.localizedDescription), for: $0) }
                await Self.discardNewEntries(in: folder, since: before)
            }
        }
    }

    private func start(toolName: String, body: @escaping (URL) async -> Void) {
        guard !isRunning, !items.isEmpty else { return }
        isRunning = true
        outputs = []
        for index in items.indices { items[index].status = .waiting }
        taskBox.set(Task { [weak self] in
            defer { self?.isRunning = false }
            do {
                let folder = try Output.runFolder(for: toolName)
                self?.outputFolder = folder
                await body(folder)
                guard let self else { return }
                // Leave no empty folder behind when nothing was produced.
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                    try? FileManager.default.removeItem(at: folder)
                    self.outputFolder = nil
                } else if AppSettings.shared.revealWhenDone, !Task.isCancelled, self.failedCount == 0 {
                    Output.reveal(self.outputs.isEmpty ? [folder] : self.outputs)
                }
            } catch {
                guard let self else { return }
                for index in self.items.indices { self.items[index].status = .failed(error.localizedDescription) }
            }
        })
    }

    private func finish(_ id: BatchItem.ID, made: [URL]) async {
        let bytes = await Self.totalSize(of: made)
        setStatus(.done(made), for: id, outputBytes: bytes)
        outputs.append(contentsOf: made)
    }

    private nonisolated static func totalSize(of urls: [URL]) async -> Int64 {
        await Task.detached { urls.reduce(Int64(0)) { $0 + Files.size($1) } }.value
    }

    private nonisolated static func listing(of folder: URL) async -> Set<String> {
        await Task.detached {
            Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        }.value
    }

    /// A job that failed or was cancelled can leave half-written files. Move whatever appeared in the run
    /// folder since `before` to the Trash (recoverable) so partial results are neither kept nor revealed.
    private nonisolated static func discardNewEntries(in folder: URL, since before: Set<String>) async {
        await Task.detached {
            let now = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in now where !before.contains(name) {
                let url = folder.appendingPathComponent(name)
                if (try? Output.trash(url)) == nil { try? FileManager.default.removeItem(at: url) }
            }
        }.value
    }

    private func status(of id: BatchItem.ID) -> BatchItem.Status? { items.first { $0.id == id }?.status }

    private func setStatus(_ status: BatchItem.Status, for id: BatchItem.ID, outputBytes: Int64? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = status
        if let outputBytes { items[index].outputBytes = outputBytes }
    }
}

/// The standard "drop files, set options, run, results land in Downloads" screen.
///
///     BatchToolView(toolName: "Compress Images", accepts: [.image], actionTitle: "Compress") {
///         OptionsPanel { OptionRow("Quality") { Slider(value: $quality) } }
///     } process: { job in
///         let out = Output.url(for: job.input, in: job.outputFolder, ext: "jpg")
///         try compress(job.input, to: out, quality: quality)
///         return [out]
///     }
public struct BatchToolView<Options: View, Preview: View>: View {
    private enum Work {
        case each((BatchJob) async throws -> [URL])
        case all(([URL], URL, @escaping @Sendable (Double) -> Void) async throws -> [URL])
    }

    private let toolName: String
    private let accepts: [UTType]
    private let actionTitle: String
    private let minimumFiles: Int
    private let reorderable: Bool
    private let dropPrompt: String
    private let canRun: Bool
    private let options: Options
    private let preview: Preview
    private let work: Work
    @StateObject private var ownedModel = BatchModel()
    private let externalModel: BatchModel?

    private var model: BatchModel { externalModel ?? ownedModel }

    /// Per-file tool: `process` runs once per input and returns the files it wrote.
    /// `preview` (optional) is shown above the file list once files are added.
    public init(
        toolName: String,
        accepts: [UTType],
        actionTitle: String,
        dropPrompt: String = "Drop files or a folder",
        canRun: Bool = true,
        model: BatchModel? = nil,
        @ViewBuilder options: () -> Options,
        @ViewBuilder preview: () -> Preview = { EmptyView() },
        process: @escaping (BatchJob) async throws -> [URL]
    ) {
        self.toolName = toolName
        self.accepts = accepts
        self.actionTitle = actionTitle
        self.minimumFiles = 1
        self.reorderable = false
        self.dropPrompt = dropPrompt
        self.canRun = canRun
        self.externalModel = model
        self.options = options()
        self.preview = preview()
        self.work = .each(process)
    }

    /// Combining tool: `processAll` gets every input (in list order, user can reorder), the run folder
    /// and a progress callback, and returns the files it wrote.
    public init(
        toolName: String,
        accepts: [UTType],
        actionTitle: String,
        minimumFiles: Int = 2,
        dropPrompt: String = "Drop files or a folder",
        canRun: Bool = true,
        model: BatchModel? = nil,
        @ViewBuilder options: () -> Options,
        @ViewBuilder preview: () -> Preview = { EmptyView() },
        processAll: @escaping ([URL], URL, @escaping @Sendable (Double) -> Void) async throws -> [URL]
    ) {
        self.toolName = toolName
        self.accepts = accepts
        self.actionTitle = actionTitle
        self.minimumFiles = minimumFiles
        self.reorderable = true
        self.dropPrompt = dropPrompt
        self.canRun = canRun
        self.externalModel = model
        self.options = options()
        self.preview = preview()
        self.work = .all(processAll)
    }

    public var body: some View {
        BatchToolBody(
            model: model, toolName: toolName, accepts: accepts, actionTitle: actionTitle,
            minimumFiles: minimumFiles, reorderable: reorderable, dropPrompt: dropPrompt, canRun: canRun,
            options: options, preview: preview,
            run: {
                switch work {
                case .each(let process): model.runEach(toolName: toolName, process: process)
                case .all(let process): model.runAll(toolName: toolName, process: process)
                }
            }
        )
    }
}

private struct BatchToolBody<Options: View, Preview: View>: View {
    @ObservedObject var model: BatchModel
    let toolName: String
    let accepts: [UTType]
    let actionTitle: String
    let minimumFiles: Int
    let reorderable: Bool
    let dropPrompt: String
    let canRun: Bool
    let options: Options
    let preview: Preview
    let run: () -> Void

    var body: some View {
        ToolLayout {
            if model.items.isEmpty {
                DropZone(types: accepts, prompt: dropPrompt) { model.addExpanding($0, types: accepts) }
            } else {
                VStack(spacing: Theme.spacing) {
                    preview
                    fileList
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                options
                Spacer(minLength: 0)
                statusCard
            }
        }
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Files").font(.headline)
                Text("\(model.items.count) · \(Files.formatBytes(model.items.reduce(0) { $0 + $1.size }))")
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Add Files…") { model.addExpanding(Files.pick(types: accepts, folders: true), types: accepts) }
                Button("Clear") { model.clear() }
            }
            .controlSize(.small)
            .disabled(model.isRunning)
            List(selection: $model.selection) {
                ForEach(model.items) { item in
                    BatchRow(item: item).tag(item.id)
                }
                .onMove { source, destination in
                    guard reorderable, !model.isRunning else { return }
                    model.items.move(fromOffsets: source, toOffset: destination)
                }
                .onDelete { offsets in
                    guard !model.isRunning else { return }
                    model.items.remove(atOffsets: offsets)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            if reorderable { OptionNote("Drag to reorder. Files are combined from top to bottom.") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in
            model.addExpanding(urls, types: accepts)
        }
        .onDisappear { model.stop() }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(model.doneCount)").font(.system(size: 30, weight: .bold, design: .rounded))
                Text("of \(model.items.count)").foregroundStyle(.secondary)
            }
            Text(statusLine).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                if let folder = model.outputFolder, !model.isRunning {
                    Button("Show in Finder") { Output.reveal(model.outputs.isEmpty ? [folder] : model.outputs) }
                }
                Spacer()
                if model.isRunning {
                    Button("Cancel") { model.cancel() }
                } else {
                    Button(actionTitle, action: run)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.items.count < minimumFiles || !canRun)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var statusLine: String {
        if model.isRunning { return "Working…" }
        if model.items.isEmpty { return "Add files to begin" }
        if model.items.count < minimumFiles { return "Add at least \(minimumFiles) files" }
        if model.failedCount > 0 { return "\(model.failedCount) failed. Hover a file for details." }
        if model.doneCount == model.items.count { return "Done. Saved in \(model.outputFolder?.lastPathComponent ?? "Downloads")." }
        return "Ready when you are"
    }
}

private struct BatchRow: View {
    let item: BatchItem

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(Files.formatBytes(item.size)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            status
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var status: some View {
        switch item.status {
        case .waiting:
            Text("Waiting").font(.caption).foregroundStyle(.secondary)
        case .running(let value):
            ProgressView(value: value).frame(width: 90)
        case .done(let outputs):
            Label(outputs.count == 1 ? Files.formatBytes(item.outputBytes) : "\(outputs.count) files", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Label("Failed", systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(.red).help(message)
        }
    }
}
