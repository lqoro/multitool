import KitCore
import SwiftUI

struct ExtractTextView: View {
    private struct Item: Identifiable {
        enum State { case waiting, working(Double), done(String), failed(String) }
        let id = UUID()
        let url: URL
        var state: State = .waiting

        var text: String? { if case .done(let text) = state { text } else { nil } }
    }

    @State private var items: [Item] = []
    @State private var selection: Item.ID?
    @AppStorage("text.extract.accurate") private var accurate = true
    @State private var error: String?
    @State private var saved: [URL] = []
    @State private var task: Task<Void, Never>?
    @State private var runID = UUID()

    private var selected: Item? { items.first { $0.id == selection } ?? items.first }
    private var finished: [Item] { items.filter { $0.text != nil } }

    var body: some View {
        ToolLayout {
            if items.isEmpty {
                DropZone(types: OCR.fileTypes, prompt: "Drop images, screenshots or PDFs") { add($0) }
            } else {
                HStack(spacing: Theme.spacing) {
                    fileList.frame(width: 240)
                    TextPane("Text", text: .constant(selected?.text ?? ""), editable: false, monospaced: false,
                             placeholder: placeholder)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Accurate recognition") { Toggle("Accurate", isOn: $accurate).toggleStyle(.switch) }
                    OptionNote("Accurate is slower but better with small print and handwriting. PDF pages that already have text are read directly.")
                }
                Spacer(minLength: 0)
                if let error { ErrorBanner(error) }
                if !saved.isEmpty { ResultBanner(saved.count == 1 ? "Saved \(saved[0].lastPathComponent)" : "Saved \(saved.count) files", urls: saved) }
                VStack(spacing: 8) {
                    HStack {
                        Button("Save as Text") { if let selected { save([selected]) } }.disabled(selected?.text == nil)
                        Spacer()
                        Button("Save All as Text") { save(finished) }.disabled(finished.count < 2)
                    }
                    if task != nil {
                        HStack { ProgressView().controlSize(.small); Text("Recognizing…").foregroundStyle(.secondary); Spacer(); Button("Cancel") { task?.cancel() } }
                    }
                }
                .card()
            }
        }
        .onChange(of: accurate) { rerun() }
    }

    private var placeholder: String {
        switch selected?.state {
        case .failed(let message): message
        case .done: "No text was found."
        default: "Recognizing…"
        }
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Files").font(.headline)
                Spacer()
                Button("Add…") { add(Files.expand(Files.pick(types: OCR.fileTypes, folders: true), types: OCR.fileTypes)) }
                Button("Clear") { task?.cancel(); items = []; saved = [] }
            }
            .controlSize(.small)
            List(selection: $selection) {
                ForEach(items) { item in
                    HStack {
                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        switch item.state {
                        case .waiting: Text("Waiting").font(.caption).foregroundStyle(.secondary)
                        case .working(let value): ProgressView(value: value).frame(width: 40)
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failed(let message): Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help(message)
                        }
                    }
                    .tag(item.id)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .card()
        .fileDrop { add(Files.expand($0, types: OCR.fileTypes)) }
    }

    private func add(_ urls: [URL]) {
        let existing = Set(items.map(\.url.standardizedFileURL.path))
        items += urls.filter { !existing.contains($0.standardizedFileURL.path) }.map { Item(url: $0) }
        if selection == nil { selection = items.first?.id }
        startIfNeeded()
    }

    private func rerun() {
        task?.cancel()
        task = nil
        for index in items.indices { items[index].state = .waiting }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard task == nil else { return }
        let accurate = accurate
        let run = UUID()
        runID = run
        task = Task {
            while let index = items.firstIndex(where: { if case .waiting = $0.state { true } else { false } }), !Task.isCancelled {
                let id = items[index].id
                setState(.working(0), for: id, run: run)
                do {
                    let text = try await OCR.text(of: items[index].url, accurate: accurate) { value in
                        Task { @MainActor in setState(.working(value), for: id, run: run) }
                    }
                    setState(.done(text), for: id, run: run)
                } catch is CancellationError {
                    setState(.waiting, for: id, run: run)
                } catch {
                    setState(.failed(error.localizedDescription), for: id, run: run)
                }
            }
            if runID == run { task = nil }
        }
    }

    private func setState(_ state: Item.State, for id: Item.ID, run: UUID) {
        guard runID == run, let index = items.firstIndex(where: { $0.id == id }) else { return }
        if case .working = state, case .done = items[index].state { return }
        items[index].state = state
    }

    private func save(_ toSave: [Item]) {
        do {
            let folder = try Output.runFolder(for: "Extract Text")
            var urls: [URL] = []
            for item in toSave {
                guard let text = item.text else { continue }
                let url = Output.url(for: item.url, in: folder, ext: "txt")
                try text.write(to: url, atomically: true, encoding: .utf8)
                urls.append(url)
            }
            saved = urls
            error = nil
            if AppSettings.shared.revealWhenDone { Output.reveal(urls) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
