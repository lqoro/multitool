import SwiftUI
import KitCore

private enum ZipMode: String, CaseIterable, Identifiable {
    case extract = "Extract", create = "Create"
    var id: String { rawValue }
}

private struct ZipRow: Identifiable {
    let id = UUID()
    let url: URL
    var listing: ArchiveListing?
    var note: String?
    var result: String?
    var failed = false
}

@MainActor
private final class ZipModel: ObservableObject {
    @Published var mode: ZipMode = .extract
    @Published var archives: [ZipRow] = []
    @Published var sources: [URL] = []
    @Published var password = ""
    @Published var skipLeftovers = true
    @Published var format: ArchiveFormat = .zip
    @Published var protect = false
    @Published var encryption: ZipEncryption = .aes256
    @Published var isRunning = false
    @Published var message: String?
    @Published var error: String?
    @Published var outputs: [URL] = []
    @Published var confirmWarning: String?
    private var task: Task<Void, Never>?

    func addArchives(_ urls: [URL]) {
        let known = Set(archives.map { $0.url.path })
        for url in urls where Archive.isArchive(url) && !known.contains(url.path) {
            let row = ZipRow(url: url)
            archives.append(row)
            Task {
                do {
                    let listing = try await Archive.list(url)
                    update(row.id) {
                        $0.listing = listing
                        $0.note = Archive.expansionWarning(listing: listing, archiveSize: Files.size(url))
                    }
                } catch {
                    update(row.id) { $0.result = error.localizedDescription; $0.failed = true }
                }
            }
        }
    }

    func addSources(_ urls: [URL]) {
        let known = Set(sources.map(\.path))
        sources.append(contentsOf: urls.filter { !known.contains($0.path) })
    }

    private func update(_ id: UUID, _ change: (inout ZipRow) -> Void) {
        guard let index = archives.firstIndex(where: { $0.id == id }) else { return }
        change(&archives[index])
    }

    func extract(force: Bool = false) {
        let warnings = archives.compactMap { row in row.note.map { "\(row.url.lastPathComponent): \($0)" } }
        if !force, !warnings.isEmpty {
            confirmWarning = warnings.joined(separator: "\n")
            return
        }
        let rows = archives, password = password, skip = skipLeftovers
        begin()
        task = Task {
            defer { isRunning = false }
            do {
                let folder = try Output.runFolder(for: "Zip & Unzip")
                var made: [URL] = []
                for row in rows {
                    if Task.isCancelled { break }
                    do {
                        let (out, removed) = try await Archive.extract(row.url, into: folder, password: password, skipMacLeftovers: skip)
                        made.append(out)
                        update(row.id) { $0.result = removed > 0 ? "Extracted. \(removed) unsafe or leftover items removed." : "Extracted."; $0.failed = false }
                    } catch is CancellationError {
                        break
                    } catch {
                        update(row.id) { $0.result = error.localizedDescription; $0.failed = true }
                    }
                }
                finish(made, folder: folder, noun: "archive")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func create() {
        let items = sources, format = format, encryption = encryption
        let password = self.protect ? self.password : ""
        begin()
        task = Task {
            defer { isRunning = false }
            do {
                let folder = try Output.runFolder(for: "Zip & Unzip")
                let name = items.count == 1 ? items[0].deletingPathExtension().lastPathComponent : "Archive"
                let output = Output.uniqueURL(in: folder, name: name, ext: format.fileExtension)
                try await Archive.create(format: format, output: output, items: items, password: password, encryption: encryption)
                finish([output], folder: folder, noun: "archive")
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    private func begin() {
        isRunning = true
        message = nil
        error = nil
        outputs = []
    }

    private func finish(_ made: [URL], folder: URL, noun: String) {
        outputs = made
        if made.isEmpty {
            // Empty run folder this run just created: removed outright on purpose.
            try? FileManager.default.removeItem(at: folder)
            error = "Nothing was written."
        } else {
            message = "Saved \(made.count) \(noun)\(made.count == 1 ? "" : "s") to \(folder.lastPathComponent)."
            if AppSettings.shared.revealWhenDone { Output.reveal(made) }
        }
    }
}

struct ZipTool: View {
    @StateObject private var model = ZipModel()

    var body: some View {
        ToolLayout {
            main
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Mode", selection: $model.mode) {
                        ForEach(ZipMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .disabled(model.isRunning)
                    if model.mode == .extract { extractOptions } else { createOptions }
                }
                Spacer(minLength: 0)
                if let message = model.message { ResultBanner(message, urls: model.outputs) }
                if let error = model.error { ErrorBanner(error) }
                runBar
            }
        }
        .confirmationDialog("Extract anyway?", isPresented: Binding(get: { model.confirmWarning != nil }, set: { if !$0 { model.confirmWarning = nil } })) {
            Button("Extract") { model.extract(force: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.confirmWarning ?? "")
        }
    }

    @ViewBuilder private var main: some View {
        if model.mode == .extract {
            if model.archives.isEmpty {
                DropZone(types: [], prompt: "Drop RAR, 7z, ZIP or TAR files") { model.addArchives($0) }
            } else {
                listCard(title: "Archives", count: model.archives.count) {
                    ForEach(model.archives) { row in archiveRow(row) }
                } add: {
                    model.addArchives(Files.expand(Files.pick(folders: false), types: []))
                } clear: { model.archives = [] }
                .fileDrop { model.addArchives(Files.expand($0, types: [])) }
            }
        } else if model.sources.isEmpty {
            RawDropArea(prompt: "Drop files or folders to zip", symbol: "doc.zipper") { model.addSources($0) }
        } else {
            listCard(title: "Items", count: model.sources.count) {
                ForEach(model.sources, id: \.self) { url in
                    HStack {
                        Thumbnail(url: url)
                        Text(url.lastPathComponent).lineLimit(1)
                        Spacer()
                        Text(FileKind.isFolder(url) ? "Folder" : Files.formatBytes(Files.size(url))).foregroundStyle(.secondary)
                    }
                }
            } add: {
                model.addSources(Files.pick(folders: true))
            } clear: { model.sources = [] }
            .fileDrop { model.addSources($0) }
        }
    }

    private func listCard<Rows: View>(
        title: String, count: Int, @ViewBuilder rows: () -> Rows, add: @escaping () -> Void, clear: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Text("\(count)").foregroundStyle(.secondary)
                Spacer()
                Button("Add…", action: add)
                Button("Clear", action: clear)
            }
            .controlSize(.small).disabled(model.isRunning)
            List { rows() }.listStyle(.inset).scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func archiveRow(_ row: ZipRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: row.url.path)).resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading) {
                    Text(row.url.lastPathComponent).lineLimit(1)
                    Text(summary(row)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Files.formatBytes(Files.size(row.url))).foregroundStyle(.secondary)
            }
            if let note = row.note { Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            if let result = row.result {
                Label(result, systemImage: row.failed ? "xmark.octagon" : "checkmark.circle")
                    .font(.caption).foregroundStyle(row.failed ? .red : .green)
            }
        }
    }

    private func summary(_ row: ZipRow) -> String {
        guard let listing = row.listing else { return row.failed ? "Could not read" : "Reading…" }
        var text = "\(listing.itemCount) items"
        if listing.totalSize > 0 { text += ", \(Files.formatBytes(listing.totalSize)) unpacked" }
        if !listing.unsafeNames.isEmpty { text += ", \(listing.unsafeNames.count) unsafe paths will be skipped" }
        return text
    }

    private static let passwordVisibilityNote = "The password is passed to the archiver on its command line, so other users on this Mac can briefly see it in the process list."

    @ViewBuilder private var extractOptions: some View {
        OptionRow("Password") { SecureField("If the archive needs one", text: $model.password).frame(width: 150) }
        OptionRow("Skip Mac leftovers") { Toggle("Skip Mac leftovers", isOn: $model.skipLeftovers).toggleStyle(.switch) }
        OptionNote("Each archive opens into its own folder. Paths that point outside that folder are never written. Passwords work for ZIP only; protected RAR and 7z files cannot be opened. \(Self.passwordVisibilityNote)")
    }

    @ViewBuilder private var createOptions: some View {
        OptionRow("Format") {
            Picker("Format", selection: $model.format) {
                ForEach(ArchiveFormat.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).fixedSize()
        }
        if model.format == .zip {
            OptionRow("Protect with a password") { Toggle("Protect", isOn: $model.protect).toggleStyle(.switch) }
            if model.protect {
                OptionRow("Password") { SecureField("Password", text: $model.password).frame(width: 150) }
                OptionNote(Self.passwordVisibilityNote)
                OptionRow("Encryption") {
                    Picker("Encryption", selection: $model.encryption) {
                        ForEach(ZipEncryption.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                }
                OptionNote("AES-256 is strong, but Finder cannot open it; Keka, The Unarchiver and 7-Zip can. ZipCrypto opens almost anywhere but is easy to crack. File names stay visible either way.")
            }
        }
    }

    private var runBar: some View {
        HStack {
            Spacer()
            if model.isRunning {
                ProgressView().controlSize(.small)
                Button("Cancel") { model.cancel() }
            } else if model.mode == .extract {
                Button("Extract") { model.extract() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(model.archives.isEmpty)
            } else {
                Button("Create \(model.format.rawValue)") { model.create() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(model.sources.isEmpty || (model.protect && model.format == .zip && model.password.isEmpty))
            }
        }
        .card()
    }
}
