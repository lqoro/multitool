import SwiftUI
import KitCore

private enum OrganizeTarget: String, CaseIterable, Identifiable {
    case folders = "Folders", photos = "Photos albums"
    var id: String { rawValue }
}

@MainActor
private final class OrganizeModel: ObservableObject {
    @Published var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    @Published var entries: [Organize.Entry] = []
    @Published var rules = Organize.loadRules() { didSet { Organize.saveRules(rules); reload() } }
    @Published var target: OrganizeTarget = .folders
    @Published var includeUnknown = false
    @Published var moveOriginals = false
    @Published var isRunning = false
    @Published var message: String?
    @Published var outputs: [URL] = []
    @Published var error: String?

    var plan: [(url: URL, group: String)] { Organize.planned(entries, includeUnknown: includeUnknown) }

    func reload() {
        do {
            entries = try Organize.entries(in: folder, rules: rules)
            error = nil
        } catch {
            entries = []
            self.error = "Could not read \(folder.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func run() {
        let plan = plan, target = target, move = moveOriginals
        isRunning = true
        message = nil
        error = nil
        outputs = []
        Task {
            defer { isRunning = false }
            do {
                switch target {
                case .folders:
                    let destination = try Output.runFolder(for: "Organize Downloads")
                    _ = try Organize.place(plan, into: destination, move: move)
                    outputs = [destination]
                    message = "\(move ? "Moved" : "Copied") \(plan.count) image\(plan.count == 1 ? "" : "s") into \(destination.lastPathComponent)."
                    if move { reload() }
                case .photos:
                    let count = try await PhotosAlbums.add(plan)
                    message = "Added \(count) image\(count == 1 ? "" : "s") to Photos albums."
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct OrganizeDownloadsTool: View {
    @StateObject private var model = OrganizeModel()
    @State private var editingRules = false
    @State private var confirmingMove = false

    var body: some View {
        ToolLayout {
            main
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                optionsPanel
                Spacer(minLength: 0)
                footer
            }
        }
        .onAppear { model.reload() }
        .sheet(isPresented: $editingRules) { RulesSheet(rules: $model.rules) }
        .confirmationDialog("Move the originals?", isPresented: $confirmingMove) {
            Button("Move") { model.run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The images leave \(model.folder.lastPathComponent) and go into the new folders. Nothing is deleted.")
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "folder")
                Text(model.folder.path).lineLimit(1).truncationMode(.head)
                Spacer()
                Button("Choose Folder…") {
                    if let url = Files.pick(multiple: false, folders: true, files: false).first {
                        model.folder = url
                        model.reload()
                    }
                }
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Reload")
            }
            .controlSize(.small)
            if model.entries.isEmpty {
                Spacer()
                Text("No images in this folder.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(model.entries) { entry in
                    HStack {
                        Thumbnail(url: entry.url)
                        Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.source ?? "No source")
                            .foregroundStyle(entry.source == nil ? .secondary : .primary)
                            .frame(width: 130, alignment: .leading)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                        Text(destination(entry)).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { urls in
            if let folder = urls.first(where: FileKind.isFolder) {
                model.folder = folder
                model.reload()
            }
        }
    }

    private func destination(_ entry: Organize.Entry) -> String {
        let name = entry.source ?? (model.includeUnknown ? Organize.unknownName : nil)
        guard let name else { return "Stays where it is" }
        return model.target == .folders ? "Folder: \(name)" : "Album: \(name)"
    }

    private var optionsPanel: some View {
        OptionsPanel {
            OptionRow("Put images in") {
                Picker("Put images in", selection: $model.target) {
                    ForEach(OrganizeTarget.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
            }
            OptionRow("Include images with no source") { Toggle("Include images with no source", isOn: $model.includeUnknown).toggleStyle(.switch) }
            if model.target == .folders {
                OptionRow("Move instead of copy") { Toggle("Move instead of copy", isOn: $model.moveOriginals).toggleStyle(.switch) }
                OptionNote("Folders go in a new dated folder in your output location. Copying leaves the originals alone.")
            } else {
                OptionNote("Photos asks for permission the first time. Albums are created when they do not exist, and the original files stay where they are.")
            }
            Button("Edit Source Names…") { editingRules = true }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = model.message { ResultBanner(message, urls: model.outputs) }
            if let error = model.error { ErrorBanner(error) }
            HStack {
                Text("\(model.plan.count) to organize").foregroundStyle(.secondary)
                Spacer()
                if model.isRunning { ProgressView().controlSize(.small) }
                Button("Organize") {
                    if model.target == .folders && model.moveOriginals { confirmingMove = true } else { model.run() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(model.plan.isEmpty || model.isRunning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct RulesSheet: View {
    @Binding var rules: [SourceRule]
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [SourceRule] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Source Names").font(.headline)
            Text("A site that matches a row (or any subdomain of it) is called by that name. Other sites use their own domain.")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach($draft) { $rule in
                    HStack {
                        TextField("Site", text: $rule.host)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                        TextField("Name", text: $rule.name)
                    }
                }
                .onDelete { draft.remove(atOffsets: $0) }
            }
            .frame(minHeight: 260)
            HStack {
                Button("Add Rule") { draft.append(SourceRule(host: "", name: "")) }
                Button("Reset to Defaults") { draft = Organize.defaultRules }
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    rules = draft.filter { !$0.host.trimmingCharacters(in: .whitespaces).isEmpty && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(width: 480)
        .onAppear { draft = rules }
    }
}
