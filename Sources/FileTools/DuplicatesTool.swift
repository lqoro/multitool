import SwiftUI
import KitCore

@MainActor
private final class DuplicatesModel: ObservableObject {
    @Published var folders: [URL] = []
    @Published var options = ScanOptions()
    @Published var minimumMB = 0
    @Published var groups: [DuplicateGroup]?
    @Published var selection = Set<URL>()
    @Published var isScanning = false
    @Published var status = ""
    @Published var message: String?
    @Published var error: String?
    private var task: Task<Void, Never>?

    var reclaimable: Int64 { groups?.reduce(0) { $0 + $1.reclaimable } ?? 0 }
    var selectedBytes: Int64 {
        (groups ?? []).reduce(0) { total, group in
            total + group.files.filter { selection.contains($0.url) }.reduce(0) { $0 + $1.size }
        }
    }

    func addFolders(_ urls: [URL]) {
        let known = Set(folders.map(\.path))
        folders.append(contentsOf: urls.filter { !known.contains($0.path) })
    }

    func scan() {
        var scanOptions = options
        scanOptions.minimumSize = Int64(minimumMB) * 1_000_000
        let roots = folders
        isScanning = true
        groups = nil
        selection = []
        message = nil
        error = nil
        task = Task {
            defer { isScanning = false }
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try Duplicates.scan(roots: roots, options: scanOptions) { text in
                        Task { @MainActor in self.status = text }
                    }
                }.value
                groups = found
                if found.isEmpty { message = "No duplicates found." }
            } catch is CancellationError {
                status = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    func select(_ pick: (DuplicateGroup) -> DuplicateFile) {
        selection = Duplicates.extras(groups: groups ?? [], keeper: pick)
    }

    func toggle(_ file: DuplicateFile, in group: DuplicateGroup) {
        if selection.contains(file.url) {
            selection.remove(file.url)
        } else if group.files.filter({ selection.contains($0.url) }).count < group.files.count - 1 {
            selection.insert(file.url)
        }
    }

    func trashSelection() {
        let report = Duplicates.remove(groups: groups ?? [], selection: selection)
        message = "Moved \(report.removed.count) file\(report.removed.count == 1 ? "" : "s") to the Trash, freeing \(Files.formatBytes(report.freed))."
        error = report.skipped.isEmpty ? nil : "Skipped: " + report.skipped.joined(separator: "; ")
        let gone = Set(report.removed)
        groups = (groups ?? []).compactMap { group in
            var copy = group
            copy.files = group.files.filter { !gone.contains($0.url) }
            return copy.files.count > 1 ? copy : nil
        }
        selection.subtract(gone)
    }
}

struct DuplicatesTool: View {
    @StateObject private var model = DuplicatesModel()
    @State private var confirming = false

    var body: some View {
        ToolLayout {
            if let groups = model.groups, !groups.isEmpty {
                results(groups)
            } else if model.folders.isEmpty {
                RawDropArea(prompt: "Drop folders to check", symbol: "square.on.square", foldersOnly: true) { model.addFolders($0) }
            } else {
                folderList
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                ScrollView { optionsPanel.padding(.trailing, 2) }
                Spacer(minLength: 0)
                footer
            }
        }
        .confirmationDialog("Move \(model.selection.count) files to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees \(Files.formatBytes(model.selectedBytes)). One copy of every file is always kept, and you can put files back from the Trash.")
        }
    }

    // MARK: Folders

    private var folderList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Folders").font(.headline)
                Spacer()
                quickAdd
                Button("Add…") { model.addFolders(Files.pick(folders: true, files: false)) }
                Button("Clear") { model.folders = []; model.groups = nil; model.message = nil }
            }
            .controlSize(.small).disabled(model.isScanning)
            List {
                ForEach(model.folders, id: \.self) { folder in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 24, height: 24)
                        Text(folder.path).lineLimit(1).truncationMode(.head)
                    }
                }
                .onDelete { model.folders.remove(atOffsets: $0) }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            if model.isScanning { HStack { ProgressView().controlSize(.small); Text(model.status).foregroundStyle(.secondary) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { model.addFolders($0.filter(FileKind.isFolder)) }
    }

    private var quickAdd: some View {
        Menu("Quick Add") {
            ForEach([
                ("Downloads", FileManager.SearchPathDirectory.downloadsDirectory),
                ("Desktop", .desktopDirectory),
                ("Documents", .documentDirectory),
                ("Pictures", .picturesDirectory),
                ("Movies", .moviesDirectory),
                ("Music", .musicDirectory),
            ], id: \.0) { name, directory in
                Button(name) {
                    if let url = FileManager.default.urls(for: directory, in: .userDomainMask).first { model.addFolders([url]) }
                }
            }
        }
        .fixedSize()
    }

    // MARK: Results

    private func results(_ groups: [DuplicateGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(groups.count) groups").font(.headline)
                Text("\(Files.formatBytes(model.reclaimable)) could be freed").foregroundStyle(.secondary).font(.callout)
                Spacer()
                selectMenu
                Button("Clear Selection") { model.selection = [] }
                Button("New Scan") { model.groups = nil }
            }
            .controlSize(.small)
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            HStack {
                                Toggle("", isOn: Binding(
                                    get: { model.selection.contains(file.url) },
                                    set: { _ in model.toggle(file, in: group) }
                                ))
                                .labelsHidden()
                                Thumbnail(url: file.url, side: 28)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(file.url.lastPathComponent).lineLimit(1)
                                    Text(file.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.head)
                                }
                                Spacer()
                                Text(file.modified.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                Button { Output.reveal([file.url]) } label: { Image(systemName: "magnifyingglass") }
                                    .buttonStyle(.borderless).help("Show in Finder")
                            }
                        }
                    } header: {
                        Text("\(group.files.count) copies of \(group.files[0].url.lastPathComponent), \(Files.formatBytes(group.size)) each")
                    }
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private var selectMenu: some View {
        Menu("Select") {
            ForEach(KeepRule.allCases) { rule in
                Button("Keep \(rule.rawValue.lowercased())") { model.select { Duplicates.keeper(in: $0, rule: rule) } }
            }
            Button("Keep the copy in a folder…") {
                if let folder = Files.pick(multiple: false, folders: true, files: false).first {
                    model.select { Duplicates.keeper(in: $0, preferring: folder) }
                }
            }
        }
        .fixedSize()
    }

    // MARK: Sidebar

    private var optionsPanel: some View {
        OptionsPanel {
            OptionRow("Skip files under (MB)") { Stepper(value: $model.minimumMB, in: 0...10_000) { Text("\(model.minimumMB)") } }
            OptionRow("Hidden files") { Toggle("Hidden files", isOn: $model.options.includeHidden).toggleStyle(.switch) }
            OptionRow("Inside packages") { Toggle("Inside packages", isOn: $model.options.includePackages).toggleStyle(.switch) }
            OptionRow("Follow links") { Toggle("Follow links", isOn: $model.options.followLinks).toggleStyle(.switch) }
            OptionNote("Files are compared by size, then their first and last 64 KB, then a SHA-256 of the whole file. Photos and other app libraries are never opened.")
        }
        .disabled(model.isScanning)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = model.message { ResultBanner(message, urls: []) }
            if let error = model.error { ErrorBanner(error) }
            HStack {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Spacer()
                    Button("Cancel") { model.cancel() }
                } else if let groups = model.groups, !groups.isEmpty {
                    Text("\(model.selection.count) selected").foregroundStyle(.secondary)
                    Spacer()
                    Button("Move to Trash") { confirming = true }
                        .buttonStyle(.borderedProminent).disabled(model.selection.isEmpty)
                } else {
                    Spacer()
                    Button("Find Duplicates") { model.scan() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(model.folders.isEmpty)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
