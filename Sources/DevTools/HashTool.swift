import SwiftUI
import KitCore

struct HashView: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let url: URL
        var digests: Digests?
        var progress = 0.0
        var error: String?
    }

    private enum Source: String, CaseIterable, Identifiable {
        case text = "Text", files = "Files"
        var id: String { rawValue }
    }

    @State private var source = Source.text
    @State private var text = ""
    @State private var entries: [Entry] = []
    @State private var selection: UUID?
    @State private var uppercase = false
    @State private var expected = ""
    @State private var task: Task<Void, Never>?
    @State private var loadError: String?

    private var current: Digests? {
        switch source {
        case .text: text.isEmpty ? nil : HashLogic.hashes(of: Data(text.utf8))
        case .files: (entries.first { $0.id == selection } ?? entries.first)?.digests
        }
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if source == .text {
                    TextPane("Text", text: $text, placeholder: "Type or paste text to hash")
                } else {
                    filesArea
                }
                if let digests = current { resultCard(digests) }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Source", selection: $source) { ForEach(Source.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden()
                    OptionRow("Uppercase") { Toggle("Uppercase", isOn: $uppercase).toggleStyle(.switch) }
                }
                compareCard
                if let loadError { ErrorBanner(loadError) }
                Spacer(minLength: 0)
            }
        }
        .onDisappear { task?.cancel() }
    }

    // MARK: Files

    @ViewBuilder private var filesArea: some View {
        if entries.isEmpty {
            DropZone(prompt: "Drop files to hash", symbol: "number") { add($0) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Files").font(.headline)
                    Spacer()
                    if task != nil { Button("Cancel") { task?.cancel() } }
                    Button("Add…") { add(Files.expand(Files.pick(folders: true), types: [])) }.disabled(task != nil)
                    Button("Clear") { entries = []; selection = nil }.disabled(task != nil)
                }
                .controlSize(.small)
                List(selection: $selection) {
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(Files.formatBytes(Files.size(entry.url))).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let error = entry.error {
                                Label("Failed", systemImage: "xmark.circle.fill").foregroundStyle(.red).font(.caption).help(error)
                            } else if entry.digests != nil {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if entry.progress > 0 {
                                ProgressView(value: entry.progress).frame(width: 90)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .tag(entry.id)
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
            .fileDrop { urls in if task == nil { add(Files.expand(urls, types: [])) } }
        }
    }

    private func add(_ urls: [URL]) {
        guard task == nil else { return }
        let known = Set(entries.map { $0.url.standardizedFileURL.path })
        let fresh = urls.filter { !known.contains($0.standardizedFileURL.path) }
        entries.append(contentsOf: fresh.map { Entry(url: $0) })
        selection = selection ?? entries.first?.id
        start()
    }

    private func start() {
        let pending = entries.filter { $0.digests == nil && $0.error == nil }.map(\.id)
        guard !pending.isEmpty else { return }
        task = Task {
            for id in pending {
                guard let url = entries.first(where: { $0.id == id })?.url else { continue }
                do {
                    let digests = try await HashLogic.hashFile(url) { value in
                        Task { @MainActor in update(id) { $0.progress = value } }
                    }
                    update(id) { $0.digests = digests }
                } catch is CancellationError {
                    update(id) { $0.error = "Cancelled" }
                    break
                } catch {
                    update(id) { $0.error = error.localizedDescription }
                }
            }
            task = nil
        }
    }

    private func update(_ id: UUID, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }

    // MARK: Results

    private func resultCard(_ digests: Digests) -> some View {
        DevCard(title: "Hashes") {
            ForEach(HashAlgorithm.allCases) { algorithm in
                if let value = digests[algorithm] {
                    ValueRow(label: algorithm.rawValue, value: uppercase ? value.uppercased() : value)
                }
            }
            HStack { Spacer(); CopyButton("Copy All", text: HashLogic.report(digests, uppercase: uppercase)).controlSize(.small) }
        }
        .frame(maxHeight: 330)
    }

    @ViewBuilder private var compareCard: some View {
        OptionsPanel("Compare", subtitle: "Paste the expected hash") {
            TextField("Expected hash", text: $expected, axis: .vertical)
                .font(.system(.callout, design: .monospaced)).lineLimit(1...4).textFieldStyle(.roundedBorder)
            if let digests = current {
                switch HashLogic.compare(expected: expected, with: digests) {
                case .empty: EmptyView()
                case .unreadable:
                    Label("That is not a hash I recognise", systemImage: "questionmark.circle").foregroundStyle(.orange).font(.callout)
                case .match(let algorithm):
                    Label("Matches \(algorithm.rawValue)", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                case .noMatch:
                    Label("Does not match", systemImage: "xmark.circle.fill").foregroundStyle(.red).font(.callout)
                }
            } else {
                OptionNote("Add text or a file first.")
            }
        }
    }
}
