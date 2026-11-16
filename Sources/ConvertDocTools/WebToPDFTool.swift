import SwiftUI
import KitCore

struct WebToPDFView: View {
    enum Layout: String, CaseIterable, Identifiable {
        case paginated = "Paginated"
        case oneLong = "One long page"
        var id: String { rawValue }
    }

    private static let pageWidth: CGFloat = 960

    @State private var addresses = ""
    @State private var files: [URL] = []
    @State private var layout: Layout = .paginated
    @State private var paper: PaperSize = .letter
    @State private var isRunning = false
    @State private var status = ""
    @State private var errors: [String] = []
    @State private var saved: [URL] = []
    @State private var task: Task<Void, Never>?

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                TextPane("Web addresses", text: $addresses, monospaced: true, placeholder: "One address per line, for example example.com/article")
                    .frame(minHeight: 160)
                filesCard
                if !errors.isEmpty { ErrorBanner(errors.joined(separator: "\n")) }
                if !saved.isEmpty { ResultBanner("Saved \(saved.count) PDF\(saved.count == 1 ? "" : "s")", urls: saved) }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("Layout") {
                        Picker("Layout", selection: $layout) { ForEach(Layout.allCases) { Text($0.rawValue).tag($0) } }
                            .frame(width: 140)
                    }
                    OptionRow("Paper") {
                        Picker("Paper", selection: $paper) { ForEach(PaperSize.allCases) { Text($0.rawValue).tag($0) } }
                            .frame(width: 100).disabled(layout == .oneLong)
                    }
                    OptionNote("Pages are loaded from the web, so links need a connection. Saved .html and .webarchive files work offline. Paginated pages may be cut between lines of text.")
                }
                Spacer(minLength: 0)
                runCard
            }
        }
    }

    private var filesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Saved pages").font(.headline)
                Spacer()
                Button("Choose…") { files += Files.pick(types: fileTypes(["html", "htm", "webarchive", "webloc"])) }
                if !files.isEmpty { Button("Clear") { files = [] } }
            }
            .controlSize(.small)
            if files.isEmpty {
                OptionNote("Drop .html, .webarchive or .webloc files here.")
            } else {
                ForEach(files, id: \.self) { Text($0.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.callout) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .fileDrop { dropped in
            files += Files.expand(dropped, types: fileTypes(["html", "htm", "webarchive", "webloc"]))
        }
    }

    private var runCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            HStack {
                Spacer()
                if isRunning {
                    Button("Cancel") { task?.cancel() }
                } else {
                    Button("Save as PDF", action: start).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(addresses.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func start() {
        let parsed = WebSource.parse(addresses: addresses)
        var sources = parsed.sources
        var problems = parsed.invalid.map { "Not a web address: \($0)" }
        for file in files {
            do { sources.append(try WebSource.from(file: file)) } catch { problems.append(error.localizedDescription) }
        }
        errors = problems
        saved = []
        guard !sources.isEmpty else { return }
        isRunning = true
        let layout = layout, paper = paper
        task = Task {
            defer { isRunning = false; status = "" }
            do {
                let folder = try Output.runFolder(for: "Web Page to PDF")
                for (index, source) in sources.enumerated() {
                    if Task.isCancelled { break }
                    status = "Saving \(index + 1) of \(sources.count): \(source.baseName)"
                    do {
                        saved.append(try await Self.save(source, layout: layout, paper: paper, folder: folder) { warning in
                            errors.append("\(source.baseName): \(warning)")
                        })
                    } catch is CancellationError {
                        break
                    } catch {
                        errors.append("\(source.baseName): \(error.localizedDescription)")
                    }
                }
                if saved.isEmpty { try? FileManager.default.removeItem(at: folder) }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
    }

    @MainActor
    static func save(_ source: WebSource, layout: Layout, paper: PaperSize, folder: URL,
                     onWarning: ((String) -> Void)? = nil) async throws -> URL {
        let rendered: WebPDFRenderer.Source
        var isLocal = false
        switch source {
        case .remote(let url): rendered = .url(url)
        case .local(let url):
            // Local files may be untrusted: no page scripts, no web loads, and only the file's own folder is readable.
            rendered = .file(url, readAccess: url.deletingLastPathComponent())
            isLocal = true
        }
        let tall = try await WebPDFRenderer.render(rendered, width: pageWidth, scriptsEnabled: !isLocal, blockNetwork: isLocal) {
            onWarning?("The page is very long and was cut off at the end.")
        }
        let data = layout == .oneLong ? tall : try PDFPaginator.paginate(tall, paper: paper.size, margin: 36)
        let target = Output.uniqueURL(in: folder, name: source.baseName, ext: "pdf")
        try data.write(to: target)
        return target
    }
}
