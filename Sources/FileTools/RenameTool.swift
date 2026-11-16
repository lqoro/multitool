import SwiftUI
import KitCore

@MainActor
private final class RenameModel: ObservableObject {
    @Published var inputs: [RenameInput] = []
    @Published var options = RenameOptions()
    @Published var sort: RenameSort = .name
    @Published var ascending = true
    @Published var lastMoves: [Rename.Move] = []
    @Published var message: String?
    @Published var error: String?

    var ordered: [RenameInput] { Rename.sorted(inputs, by: sort, ascending: ascending) }
    var plan: RenamePlan { Rename.plan(ordered, options: options) }

    func add(_ urls: [URL]) {
        let known = Set(inputs.map { $0.url.standardizedFileURL.path })
        for url in urls where !known.contains(url.standardizedFileURL.path) {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            inputs.append(RenameInput(
                url: url,
                created: values?.creationDate ?? Date(),
                modified: values?.contentModificationDate ?? Date()
            ))
        }
    }

    func rename() {
        let moves = Rename.moves(from: plan)
        do {
            lastMoves = try Rename.apply(moves)
            message = "Renamed \(moves.count) file\(moves.count == 1 ? "" : "s")."
            error = nil
            reload(moves.map { ($0.from, $0.to) })
        } catch {
            self.error = error.localizedDescription
            message = nil
        }
    }

    func undo() {
        do {
            try Rename.undo(lastMoves)
            message = "Restored \(lastMoves.count) original name\(lastMoves.count == 1 ? "" : "s")."
            error = nil
            reload(lastMoves.map { ($0.to, $0.from) })
            lastMoves = []
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Points the list at the files' new locations so it can be renamed again.
    private func reload(_ changes: [(from: URL, to: URL)]) {
        let map = Dictionary(changes.map { ($0.from.standardizedFileURL.path, $0.to) }, uniquingKeysWith: { a, _ in a })
        inputs = inputs.map { input in
            var copy = input
            if let moved = map[input.url.standardizedFileURL.path] { copy.url = moved }
            return copy
        }
    }
}

struct RenameTool: View {
    @StateObject private var model = RenameModel()
    @State private var confirming = false

    var body: some View {
        let plan = model.plan
        ToolLayout {
            if model.inputs.isEmpty {
                DropZone(prompt: "Drop files or folders to rename", symbol: "pencil.line") { model.add($0) }
            } else {
                previewList(plan)
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                ScrollView { optionsPanel.padding(.trailing, 2) }
                Spacer(minLength: 0)
                footer(plan)
            }
        }
        .confirmationDialog(
            "Rename \(plan.changes.count) file\(plan.changes.count == 1 ? "" : "s") in place?",
            isPresented: $confirming
        ) {
            Button("Rename") { model.rename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes the names of your original files where they are. Use Undo straight after if the result is wrong.")
        }
    }

    // MARK: Preview

    private func previewList(_ plan: RenamePlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Preview").font(.headline)
                Text("\(plan.changes.count) of \(model.inputs.count) will change").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Picker("Sort by", selection: $model.sort) {
                    ForEach(RenameSort.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Button { model.ascending.toggle() } label: {
                    Image(systemName: model.ascending ? "arrow.up" : "arrow.down")
                }
                .help(model.ascending ? "Ascending" : "Descending")
                Button("Add…") { model.add(Files.expand(Files.pick(folders: true), types: [])) }
                Button("Clear") { model.inputs = []; model.message = nil }
            }
            .controlSize(.small)
            List(plan.items) { item in row(item) }
                .listStyle(.inset).scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { model.add(Files.expand($0, types: [])) }
    }

    private func row(_ item: RenameItem) -> some View {
        HStack(spacing: 8) {
            Text(item.oldName).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(item.status == .unchanged ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.newName).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(color(item.status))
                if case .conflict(let reason) = item.status { Text(reason).font(.caption).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func color(_ status: RenameStatus) -> Color {
        switch status {
        case .unchanged: .secondary
        case .ready: .primary
        case .conflict: .red
        }
    }

    // MARK: Options

    private var optionsPanel: some View {
        OptionsPanel {
            Picker("Mode", selection: $model.options.mode) {
                ForEach(RenameMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            switch model.options.mode {
            case .replace: replaceOptions
            case .add: addOptions
            case .format: formatOptions
            case .changeCase: caseOptions
            }
        }
    }

    @ViewBuilder private var replaceOptions: some View {
        let binding = $model.options
        OptionRow("Find") { TextField("Text to find", text: binding.find).frame(width: 150) }
        OptionRow("Replace with") { TextField("Replacement", text: binding.replacement).frame(width: 150) }
        OptionRow("Regular expression") { Toggle("Regular expression", isOn: binding.useRegex).toggleStyle(.switch) }
        OptionRow("Match case") { Toggle("Match case", isOn: binding.caseSensitive).toggleStyle(.switch) }
        OptionRow("Include extension") { Toggle("Include extension", isOn: binding.includeExtension).toggleStyle(.switch) }
        if model.options.useRegex { OptionNote("Use $1, $2 in the replacement to insert captured groups.") }
    }

    @ViewBuilder private var addOptions: some View {
        let binding = $model.options
        OptionRow("Text") { TextField("Text to add", text: binding.addText).frame(width: 150) }
        OptionRow("Position") {
            Picker("Position", selection: binding.addAtStart) {
                Text("Start").tag(true)
                Text("End").tag(false)
            }
            .pickerStyle(.segmented).fixedSize()
        }
        OptionNote("The extension is always kept as it is.")
    }

    @ViewBuilder private var formatOptions: some View {
        let binding = $model.options
        OptionRow("Add") {
            Picker("Add", selection: binding.appendDate) {
                Text("Number").tag(false)
                Text("Date").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
        }
        OptionRow("New name") { Toggle("Use a new name", isOn: binding.useCustomName).toggleStyle(.switch) }
        if model.options.useCustomName {
            OptionRow("Name") { TextField("Name", text: binding.customName).frame(width: 150) }
        }
        OptionRow("Placed") {
            Picker("Placed", selection: binding.appendBefore) {
                Text("After").tag(false)
                Text("Before").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
        }
        OptionRow("Separator") { TextField("Separator", text: binding.separator).frame(width: 60) }
        if model.options.appendDate {
            OptionRow("Date from") {
                Picker("Date from", selection: binding.dateSource) {
                    ForEach(RenameDateSource.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
            }
            OptionRow("Format") { TextField("yyyy-MM-dd", text: binding.dateFormat).frame(width: 130) }
            OptionNote("Dates come from the file on disk, not from photo metadata. Sort the list first if the order matters.")
        } else {
            OptionRow("Start at") { Stepper(value: binding.startNumber, in: 0...999_999) { Text("\(model.options.startNumber)") } }
            OptionRow("Digits") { Stepper(value: binding.digits, in: 1...8) { Text("\(model.options.digits)") } }
            OptionNote("Numbers follow the order of the list. Sort it first if the order matters.")
        }
    }

    @ViewBuilder private var caseOptions: some View {
        let binding = $model.options
        OptionRow("Style") {
            Picker("Style", selection: binding.caseStyle) {
                ForEach(RenameCase.allCases) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
        }
        OptionRow("Include extension") { Toggle("Include extension", isOn: binding.includeExtension).toggleStyle(.switch) }
    }

    // MARK: Footer

    private func footer(_ plan: RenamePlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let optionsError = plan.optionsError { ErrorBanner(optionsError) }
            else if plan.conflictCount > 0 { ErrorBanner("\(plan.conflictCount) name\(plan.conflictCount == 1 ? "" : "s") in conflict. Change the options until none are marked red.") }
            if let error = model.error { ErrorBanner(error) }
            if let message = model.message { ResultBanner(message, urls: []) }
            HStack {
                Button("Undo") { model.undo() }.disabled(model.lastMoves.isEmpty)
                Spacer()
                Button("Rename") { confirming = true }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!plan.canApply)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
