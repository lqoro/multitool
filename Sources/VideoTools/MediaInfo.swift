import SwiftUI
import KitCore

@MainActor
final class MediaInfoModel: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let url: URL
        var report: MediaReport?
        var json: Data?
        var error: String?
    }

    @Published var entries: [Entry] = []
    @Published var selection: Entry.ID?
    @Published var exportError: String?
    @Published var exported: [URL] = []

    var selected: Entry? { entries.first { $0.id == selection } ?? entries.first }

    func add(_ urls: [URL]) {
        let existing = Set(entries.map(\.url.standardizedFileURL.path))
        let fresh = urls.filter { !existing.contains($0.standardizedFileURL.path) }.map { Entry(url: $0) }
        entries += fresh
        if selection == nil { selection = entries.first?.id }
        for entry in fresh {
            Task {
                do {
                    let info = try await FFmpeg.probe(entry.url)
                    let report = try MediaReport(fileName: entry.url.lastPathComponent, sizeBytes: Files.size(entry.url), json: info.rawJSON)
                    update(entry.id) { $0.report = report; $0.json = info.rawJSON }
                } catch {
                    update(entry.id) { $0.error = error.localizedDescription }
                }
            }
        }
    }

    func clear() {
        entries = []
        selection = nil
        exported = []
        exportError = nil
    }

    /// Writes the ffprobe data as pretty JSON: one file for `only`, or one combined file for everything.
    func export(only: Entry?) {
        exportError = nil
        do {
            let chosen = only.map { [$0] } ?? entries
            let items: [[String: Any]] = try chosen.compactMap { entry in
                guard let json = entry.json else { return nil }
                return ["file": entry.url.path, "probe": try JSONSerialization.jsonObject(with: json)]
            }
            guard !items.isEmpty else { throw ToolError("No media information to export yet.") }
            let folder = try Output.runFolder(for: "Media Info")
            let name = only.map { $0.url.deletingPathExtension().lastPathComponent } ?? "Media Info"
            let url = Output.uniqueURL(in: folder, name: name, ext: "json")
            let object: Any = only == nil ? items : items[0]
            try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
            exported = [url]
            if AppSettings.shared.revealWhenDone { Output.reveal([url]) }
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func update(_ id: Entry.ID, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }
}

struct MediaInfoView: View {
    @StateObject private var model = MediaInfoModel()

    var body: some View {
        FFmpegGate {
            ToolLayout {
                if model.entries.isEmpty {
                    DropZone(types: VideoKit.audioOrVideoTypes, prompt: "Drop videos or audio files") { model.add($0) }
                } else {
                    reportPane
                }
            } sidebar: {
                VStack(spacing: Theme.spacing) {
                    if !model.entries.isEmpty { fileList }
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
    }

    private var reportPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                if let entry = model.selected {
                    if let error = entry.error {
                        ErrorBanner(error)
                    } else if let report = entry.report {
                        ForEach(report.sections) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title).font(.headline)
                                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                                    ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                                        GridRow {
                                            Text(row.0).foregroundStyle(.secondary)
                                            Text(row.1).textSelection(.enabled)
                                        }
                                    }
                                }
                                .font(.callout)
                                if section.title == "Recording", let location = report.location {
                                    Button("Open Location in Maps") {
                                        if let url = URL(string: "https://maps.apple.com/?ll=\(location.latitude),\(location.longitude)&q=Recorded%20here") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }.controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card()
                        }
                        if !report.hasRecordingMetadata {
                            OptionNote("This file stores no creation date, device or location.")
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .fileDrop { model.add(Files.expand($0, types: VideoKit.audioOrVideoTypes)) }
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Files").font(.headline)
                Spacer()
                Button("Add…") { model.add(Files.expand(Files.pick(types: VideoKit.audioOrVideoTypes, folders: true), types: VideoKit.audioOrVideoTypes)) }
                Button("Clear") { model.clear() }
            }.controlSize(.small)
            List(selection: $model.selection) {
                ForEach(model.entries) { entry in
                    Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle).tag(entry.id)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 120, maxHeight: 260)
        }
        .card()
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.exportError { ErrorBanner(error) }
            if let url = model.exported.first { ResultBanner("Saved \(url.lastPathComponent)", urls: model.exported) }
            HStack {
                CopyButton("Copy as Text", text: model.selected?.report?.text ?? "")
                    .disabled(model.selected?.report == nil)
                Spacer()
            }
            HStack {
                Button("Export JSON") { model.export(only: model.selected) }
                    .disabled(model.selected?.json == nil)
                Button("Export All") { model.export(only: nil) }
                    .disabled(model.entries.count < 2)
                Spacer()
            }
            OptionNote("Files are only read, never changed.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
