import Foundation

/// One scanned folder with the total size of everything below it.
final class FolderNode: Identifiable {
    let url: URL
    var size: Int64 = 0
    var children: [FolderNode] = []
    var isUnreadable = false
    weak var parent: FolderNode?

    var id: String { url.path }

    init(url: URL, parent: FolderNode? = nil) {
        self.url = url
        self.parent = parent
    }
}

struct SizedFile: Identifiable, Hashable {
    let url: URL
    let size: Int64
    var id: String { url.path }
}

struct StorageScan {
    let root: FolderNode
    var largestFiles: [SizedFile]
    let fileCount: Int
    let unreadableFolders: Int
}

/// A row in the folder browser: a subfolder (with its scanned node) or a file.
struct StorageEntry: Identifiable {
    let url: URL
    let size: Int64
    let node: FolderNode?
    var id: String { url.path }
    var isFolder: Bool { node != nil }
}

enum StorageScanner {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
    static let progressInterval = 2_000
    /// Skipped when scanning the startup disk: other volumes and the firmlinked copy of the data volume.
    static let startupDiskSkips: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/.vol"]

    /// Walks `rootURL` and sizes every folder. Symlinks are not followed. Hard-linked files count once per link.
    static func scan(
        _ rootURL: URL,
        skipping: Set<String> = [],
        keepLargest: Int = 200,
        onProgress: (Int, URL) -> Void = { _, _ in },
        isCancelled: () -> Bool = { false }
    ) -> StorageScan {
        var largest: [SizedFile] = []
        var threshold: Int64 = 0
        var fileCount = 0
        var unreadable = 0
        let keySet = Set(keys)
        // Directory listings report real paths (/private/var/...), so match skips on those too.
        let skipPaths = skipping.union(skipping.map(realPath))

        func visit(_ node: FolderNode) {
            if isCancelled() { return }
            guard let children = try? FileManager.default.contentsOfDirectory(at: node.url, includingPropertiesForKeys: keys, options: []) else {
                node.isUnreadable = true
                unreadable += 1
                return
            }
            for child in children {
                guard let values = try? child.resourceValues(forKeys: keySet), values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    if skipPaths.contains(child.path) { continue }
                    let childNode = FolderNode(url: child, parent: node)
                    visit(childNode)
                    node.children.append(childNode)
                    node.size += childNode.size
                } else {
                    let size = DiskSize.ofFile(values)
                    node.size += size
                    fileCount += 1
                    if fileCount % progressInterval == 0 { onProgress(fileCount, child) }
                    if size > threshold {
                        largest.append(SizedFile(url: child, size: size))
                        if largest.count >= keepLargest * 2 {
                            largest = trimmed(largest, to: keepLargest)
                            threshold = largest.last?.size ?? 0
                        }
                    }
                }
            }
        }

        let root = FolderNode(url: rootURL)
        visit(root)
        return StorageScan(root: root, largestFiles: trimmed(largest, to: keepLargest), fileCount: fileCount, unreadableFolders: unreadable)
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func trimmed(_ files: [SizedFile], to count: Int) -> [SizedFile] {
        Array(files.sorted { $0.size > $1.size }.prefix(count))
    }

    /// Subfolders (from the scan) and files (listed now) of `node`, largest first.
    static func entries(of node: FolderNode) -> [StorageEntry] {
        var entries = node.children.map { StorageEntry(url: $0.url, size: $0.size, node: $0) }
        let folderPaths = Set(node.children.map(\.url.path))
        let keySet = Set(keys)
        let children = (try? FileManager.default.contentsOfDirectory(at: node.url, includingPropertiesForKeys: keys, options: [])) ?? []
        for child in children where !folderPaths.contains(child.path) {
            guard let values = try? child.resourceValues(forKeys: keySet), values.isDirectory != true, values.isSymbolicLink != true else { continue }
            entries.append(StorageEntry(url: child, size: DiskSize.ofFile(values), node: nil))
        }
        return entries.sorted { $0.size > $1.size }
    }

    /// Takes a trashed folder out of the tree and corrects every ancestor's total.
    static func remove(_ node: FolderNode) {
        guard let parent = node.parent else { return }
        parent.children.removeAll { $0 === node }
        subtract(node.size, from: parent)
    }

    /// Corrects totals after a file of `size` directly inside `node` was trashed.
    static func subtract(_ size: Int64, from node: FolderNode) {
        var current: FolderNode? = node
        while let folder = current {
            folder.size = max(folder.size - size, 0)
            current = folder.parent
        }
    }
}

enum StorageRules {
    static let systemPrefixes = ["/System", "/usr", "/bin", "/sbin", "/private", "/Library", "/opt", "/cores", "/dev", "/etc", "/var", "/tmp"]
    static let protectedHomeFolders = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]

    /// Whether Storage Explorer offers to trash `url`. System locations, the home folder's standard
    /// folders and the direct children of ~/Library (Preferences, Application Support, ...) are off limits.
    static func canTrash(_ url: URL, home: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if ["/", "/Applications", "/Users", "/Volumes", "/Users/Shared", homePath].contains(path) { return false }
        if systemPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        let parent = url.standardizedFileURL.deletingLastPathComponent().path
        if parent == "/Users" || parent == "/Volumes" { return false }
        if parent == homePath && protectedHomeFolders.contains(url.lastPathComponent) { return false }
        if parent == homePath + "/Library" { return false }
        return true
    }
}
