import SwiftUI
import KitCore

@MainActor
final class HogsModel: ObservableObject {
    @Published private(set) var categories: [HogCategory] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @Published var selection = Set<String>()
    @Published var error: String?
    @Published var pending: PendingAction?
    private var task: Task<Void, Never>?
    private let home = FileManager.default.homeDirectoryForCurrentUser

    var selectedItems: [(url: URL, size: Int64)] {
        categories.flatMap(\.items).filter { selection.contains($0.id) }.map { (url: $0.url, size: $0.size) }
    }

    var totalSize: Int64 { categories.reduce(0) { $0 + $1.totalSize } }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        error = nil
        selection = []
        categories = []
        let home = home
        task = Task {
            for source in SpaceHogs.sources {
                if Task.isCancelled { break }
                let worker = Task.detached(priority: .userInitiated) { () -> [HogItem] in
                    var sized: [HogItem] = []
                    for var item in SpaceHogs.items(for: source, home: home) {
                        if Task.isCancelled { break }
                        item.size = DiskSize.of(item.url)
                        if item.size >= SpaceHogs.minimumListedSize { sized.append(item) }
                    }
                    return sized.sorted { $0.size > $1.size }
                }
                let items = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                if !items.isEmpty && !Task.isCancelled { categories.append(HogCategory(source: source, items: items)) }
            }
            isScanning = false
            hasScanned = true
        }
    }

    func cancel() { task?.cancel() }

    func toggle(_ item: HogItem) {
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func setAll(_ category: HogCategory, selected: Bool) {
        let ids = category.items.map(\.id)
        if selected { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func requestTrash() {
        // Protected locations are never offered, even if a stale selection still holds one.
        let items = selectedItems.filter { StorageRules.canTrash($0.url, home: home) }
        guard !items.isEmpty else { return }
        let total = Files.formatBytes(items.reduce(0) { $0 + $1.size })
        let names = items.prefix(5).map { $0.url.path.replacingOccurrences(of: home.path, with: "~") }.joined(separator: "\n")
        let more = items.count > 5 ? "\n…and \(items.count - 5) more" : ""
        pending = PendingAction(
            title: "Move \(items.count) \(items.count == 1 ? "item" : "items") (\(total)) to the Trash?",
            message: "\(names)\(more)\n\nNothing is deleted for good until you empty the Trash.",
            confirmLabel: "Move to Trash"
        ) { [weak self] in self?.trash(items.map(\.url)) }
    }

    private func trash(_ urls: [URL]) {
        let result = trashAll(urls)
        error = result.failures.isEmpty ? nil : "Could not move to the Trash:\n" + result.failures.joined(separator: "\n")
        let gone = Set(result.trashed.map(\.path))
        selection.subtract(gone)
        categories = categories.compactMap { category in
            var copy = category
            copy.items.removeAll { gone.contains($0.id) }
            return copy.items.isEmpty ? nil : copy
        }
    }
}

struct SpaceHogsView: View {
    @ObservedObject var model: HogsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Text("Measuring…").foregroundStyle(.secondary)
                    Button("Cancel") { model.cancel() }
                } else {
                    Button(model.hasScanned ? "Rescan" : "Scan") { model.scan() }.buttonStyle(.borderedProminent)
                    if model.hasScanned { Text("\(Files.formatBytes(model.totalSize)) found").foregroundStyle(.secondary) }
                }
                Spacer()
            }
            if model.categories.isEmpty {
                EmptyState(
                    symbol: "sparkle.magnifyingglass",
                    title: model.hasScanned && !model.isScanning ? "Nothing sizeable found" : "Check the usual suspects",
                    detail: "Xcode build data and simulators, iPhone backups, app caches, logs and downloads you have not touched in months. You review everything before anything moves."
                )
            } else {
                List {
                    ForEach(model.categories) { category in
                        Section {
                            ForEach(category.items) { item in row(item) }
                        } header: {
                            header(category)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func header(_ category: HogCategory) -> some View {
        let allSelected = category.items.allSatisfy { model.selection.contains($0.id) }
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(category.source.title, systemImage: category.source.symbol).font(.headline).foregroundStyle(.primary)
                Text(Files.formatBytes(category.totalSize)).foregroundStyle(.secondary)
                Spacer()
                Button(allSelected ? "Select None" : "Select All") { model.setAll(category, selected: !allSelected) }
                    .controlSize(.small)
            }
            Text(category.source.note).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func row(_ item: HogItem) -> some View {
        HStack(spacing: 8) {
            Toggle("Select \(item.title)", isOn: Binding(get: { model.selection.contains(item.id) }, set: { _ in model.toggle(item) }))
                .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Files.formatBytes(item.size)).font(.callout.monospacedDigit())
        }
        .contextMenu { Button("Show in Finder") { Output.reveal([item.url]) } }
    }
}
