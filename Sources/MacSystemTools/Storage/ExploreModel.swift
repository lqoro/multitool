import SwiftUI
import KitCore

@MainActor
final class ExploreModel: ObservableObject {
    enum Target: String, CaseIterable, Identifiable {
        case home = "Home Folder", disk = "Startup Disk", other = "Other Folder"
        var id: String { rawValue }
    }

    @Published var target: Target = .home
    @Published var otherFolder: URL?
    @Published private(set) var scan: StorageScan?
    @Published private(set) var current: FolderNode?
    @Published private(set) var entries: [StorageEntry] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress = ""
    @Published var selection = Set<String>()
    @Published var showLargestFiles = false
    @Published var error: String?
    @Published var pending: PendingAction?
    private var task: Task<Void, Never>?
    let home = FileManager.default.homeDirectoryForCurrentUser

    var scanRoot: URL? {
        switch target {
        case .home: home
        case .disk: URL(fileURLWithPath: "/")
        case .other: otherFolder
        }
    }

    /// Folders from the scan root down to the one on screen.
    var breadcrumb: [FolderNode] {
        var chain: [FolderNode] = []
        var node = current
        while let folder = node {
            chain.insert(folder, at: 0)
            node = folder.parent
        }
        return chain
    }

    var selectedItems: [(url: URL, size: Int64)] {
        let rows: [(URL, Int64)] = showLargestFiles
            ? (scan?.largestFiles ?? []).map { ($0.url, $0.size) }
            : entries.map { ($0.url, $0.size) }
        return rows.filter { selection.contains($0.0.path) }.map { (url: $0.0, size: $0.1) }
    }

    func canTrash(_ url: URL) -> Bool { StorageRules.canTrash(url, home: home) }

    func chooseFolder() {
        guard let url = Files.pick(multiple: false, folders: true, files: false).first else { return }
        otherFolder = url
        target = .other
    }

    func startScan() {
        guard let root = scanRoot, !isScanning else { return }
        isScanning = true
        error = nil
        scan = nil
        current = nil
        entries = []
        selection = []
        progress = "Starting…"
        let skips = target == .disk ? StorageScanner.startupDiskSkips : []
        task = Task {
            let worker = Task.detached(priority: .userInitiated) {
                StorageScanner.scan(root, skipping: skips, onProgress: { count, url in
                    Task { @MainActor in self.progress = "\(count.formatted()) files · \(url.deletingLastPathComponent().path)" }
                }, isCancelled: { Task.isCancelled })
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            isScanning = false
            if Task.isCancelled {
                progress = ""
                return
            }
            scan = result
            if result.root.isUnreadable { error = "Could not read \(root.path)." }
            open(result.root)
        }
    }

    func cancel() { task?.cancel() }

    func open(_ node: FolderNode) {
        current = node
        entries = StorageScanner.entries(of: node)
        selection = []
    }

    func toggle(_ url: URL) {
        if selection.contains(url.path) { selection.remove(url.path) } else { selection.insert(url.path) }
    }

    func requestTrash() {
        // Protected locations are never offered, even if a stale selection still holds one.
        let items = selectedItems.filter { canTrash($0.url) }
        guard !items.isEmpty else { return }
        let total = Files.formatBytes(items.reduce(0) { $0 + $1.size })
        let names = items.prefix(5).map { $0.url.lastPathComponent }.joined(separator: "\n")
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
        guard var scan, let current else { return }
        for url in result.trashed {
            if let node = find(url, under: scan.root) {
                StorageScanner.remove(node)
            } else if let file = entries.first(where: { $0.url == url }) {
                StorageScanner.subtract(file.size, from: current)
            } else if let file = scan.largestFiles.first(where: { $0.url == url }),
                      let folder = find(url.deletingLastPathComponent(), under: scan.root) {
                StorageScanner.subtract(file.size, from: folder)
            }
            let prefix = url.path + "/"
            scan.largestFiles.removeAll { $0.url == url || $0.url.path.hasPrefix(prefix) }
        }
        self.scan = scan
        open(current)
    }

    /// The scanned node for `url`, found by walking down from `root`.
    private func find(_ url: URL, under root: FolderNode) -> FolderNode? {
        let path = url.path
        var node = root
        while node.url.path != path {
            guard let next = node.children.first(where: { path == $0.url.path || path.hasPrefix($0.url.path + "/") }) else { return nil }
            node = next
        }
        return node
    }
}
