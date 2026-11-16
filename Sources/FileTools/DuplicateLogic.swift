import CryptoKit
import Foundation
import KitCore

struct DuplicateFile: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let size: Int64
    let modified: Date
}

struct DuplicateGroup: Identifiable, Equatable {
    let id = UUID()
    let size: Int64
    var files: [DuplicateFile]
    var reclaimable: Int64 { size * Int64(files.count - 1) }

    static func == (a: DuplicateGroup, b: DuplicateGroup) -> Bool { a.id == b.id }
}

struct ScanOptions: Equatable {
    var minimumSize: Int64 = 0
    var includeHidden = false
    var includePackages = false
    var followLinks = false
}

enum KeepRule: String, CaseIterable, Identifiable {
    case newest = "Newest", oldest = "Oldest", shortestPath = "Shortest path"
    var id: String { rawValue }
}

enum Duplicates {
    /// App libraries manage their own files, so they are never opened, whatever the options say.
    static let protectedExtensions: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "aplibrary"]
    static let edgeBytes = 64 * 1024

    // MARK: Scanning

    /// Walks `roots` and returns groups of byte-identical files, largest reclaimable space first.
    /// Reads nothing but file contents; changes nothing.
    static func scan(
        roots: [URL], options: ScanOptions,
        progress: ((String) -> Void)? = nil
    ) throws -> [DuplicateGroup] {
        progress?("Listing files")
        let files = try collect(roots: roots, options: options)
        var bySize: [Int64: [DuplicateFile]] = [:]
        for file in files { bySize[file.size, default: []].append(file) }

        var groups: [DuplicateGroup] = []
        let candidates = bySize.filter { $0.value.count > 1 }
        var done = 0
        for (size, sameSize) in candidates {
            try checkCancelled()
            progress?("Comparing \(done + 1) of \(candidates.count) size groups")
            done += 1
            var byEdges: [Data: [DuplicateFile]] = [:]
            for file in sameSize {
                try checkCancelled()
                guard let edges = try? edgeFingerprint(file.url, size: size) else { continue }
                byEdges[edges, default: []].append(file)
            }
            for similar in byEdges.values where similar.count > 1 {
                var byHash: [String: [DuplicateFile]] = [:]
                for file in similar {
                    try checkCancelled()
                    guard let hash = try? sha256(file.url) else { continue }
                    byHash[hash, default: []].append(file)
                }
                for identical in byHash.values where identical.count > 1 {
                    groups.append(DuplicateGroup(size: size, files: identical.sorted { $0.url.path < $1.url.path }))
                }
            }
        }
        return groups.sorted { $0.reclaimable > $1.reclaimable }
    }

    private static func checkCancelled() throws {
        if Task.isCancelled { throw CancellationError() }
    }

    static func collect(roots: [URL], options: ScanOptions) throws -> [DuplicateFile] {
        var seenFiles = Set<String>()   // device:inode, so hard links and repeated links count once
        var seenRoots = Set<String>()
        var result: [DuplicateFile] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]

        func add(_ url: URL) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize.map(Int64.init), size > 0, size >= options.minimumSize,
                  let identity = identity(of: url), seenFiles.insert(identity).inserted else { return }
            result.append(DuplicateFile(url: url, size: size, modified: values.contentModificationDate ?? .distantPast))
        }

        func walk(_ root: URL) throws {
            let resolved = root.resolvingSymlinksInPath().standardizedFileURL.path
            guard seenRoots.insert(resolved).inserted else { return }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else { return }
            guard isDirectory.boolValue else { add(root); return }
            var enumOptions: FileManager.DirectoryEnumerationOptions = []
            if !options.includeHidden { enumOptions.insert(.skipsHiddenFiles) }
            if !options.includePackages { enumOptions.insert(.skipsPackageDescendants) }
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: enumOptions) else { return }
            while let url = enumerator.nextObject() as? URL {
                try checkCancelled()
                if protectedExtensions.contains(url.pathExtension.lowercased()) { enumerator.skipDescendants(); continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true || values?.isAliasFile == true {
                    guard options.followLinks, let target = linkTarget(url) else { continue }
                    var targetIsDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: target.path, isDirectory: &targetIsDirectory), targetIsDirectory.boolValue {
                        try walk(target)
                    } else {
                        add(target)
                    }
                    continue
                }
                add(url)
            }
        }
        for root in roots { try walk(root) }
        return result
    }

    private static func linkTarget(_ url: URL) -> URL? {
        if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            let target = url.resolvingSymlinksInPath()
            return protectedExtensions.contains(target.pathExtension.lowercased()) ? nil : target
        }
        var stale = false
        guard let data = try? URL.bookmarkData(withContentsOf: url),
              let target = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
              !protectedExtensions.contains(target.pathExtension.lowercased()) else { return nil }
        return target
    }

    private static func identity(of url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    // MARK: Fingerprints

    /// First and last 64 KB. Cheap, and rules out almost every same-size file that differs.
    static func edgeFingerprint(_ url: URL, size: Int64) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: edgeBytes) ?? Data()
        if size > Int64(edgeBytes) {
            try handle.seek(toOffset: UInt64(max(size - Int64(edgeBytes), Int64(edgeBytes))))
            data.append(try handle.readToEnd() ?? Data())
        }
        return data
    }

    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Choosing keepers

    static func keeper(in group: DuplicateGroup, rule: KeepRule) -> DuplicateFile {
        let files = group.files
        switch rule {
        case .newest: return files.max { $0.modified < $1.modified } ?? files[0]
        case .oldest: return files.min { $0.modified < $1.modified } ?? files[0]
        case .shortestPath: return files.min { ($0.url.path.count, $0.url.path) < ($1.url.path.count, $1.url.path) } ?? files[0]
        }
    }

    /// The copy inside `folder` if there is one (the shortest path wins a tie); otherwise the first file.
    static func keeper(in group: DuplicateGroup, preferring folder: URL) -> DuplicateFile {
        let prefix = folder.standardizedFileURL.path + "/"
        let inside = group.files.filter { $0.url.standardizedFileURL.path.hasPrefix(prefix) }
        return inside.min { $0.url.path.count < $1.url.path.count } ?? group.files[0]
    }

    /// Every file except the keeper of each group.
    static func extras(groups: [DuplicateGroup], keeper: (DuplicateGroup) -> DuplicateFile) -> Set<URL> {
        var result = Set<URL>()
        for group in groups {
            let kept = keeper(group)
            for file in group.files where file.url != kept.url { result.insert(file.url) }
        }
        return result
    }

    // MARK: Removing

    struct RemovalReport: Equatable {
        var removed: [URL] = []
        var freed: Int64 = 0
        var skipped: [String] = []
    }

    /// Sends the selected files to the Trash. Per group at least one file is always left alone, and a
    /// file whose size or date changed since the scan is skipped. `trash` is injectable for tests.
    static func remove(
        groups: [DuplicateGroup], selection: Set<URL>,
        trash: (URL) throws -> Void = Output.trash
    ) -> RemovalReport {
        var report = RemovalReport()
        for group in groups {
            var chosen = group.files.filter { selection.contains($0.url) }
            if chosen.count == group.files.count {
                let spared = chosen.removeLast()
                report.skipped.append("\(spared.url.lastPathComponent): kept, because every copy was selected")
            }
            for file in chosen {
                // A URL caches what it read during the scan; ask the disk again.
                let values = try? URL(fileURLWithPath: file.url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                guard let size = values?.fileSize, Int64(size) == file.size,
                      let modified = values?.contentModificationDate,
                      abs(modified.timeIntervalSince(file.modified)) < 1 else {
                    report.skipped.append("\(file.url.lastPathComponent): changed or missing since the scan")
                    continue
                }
                do {
                    try trash(file.url)
                    report.removed.append(file.url)
                    report.freed += file.size
                } catch {
                    report.skipped.append("\(file.url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return report
    }
}
