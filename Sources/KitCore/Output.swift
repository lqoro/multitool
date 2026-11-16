import AppKit
import UniformTypeIdentifiers

/// User settings shared by every tool.
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    /// Folder that holds every run folder. Defaults to ~/Downloads.
    @Published public var outputRoot: URL {
        didSet { defaults.set(outputRoot.path, forKey: "outputRoot") }
    }
    @Published public var revealWhenDone: Bool {
        didSet { defaults.set(revealWhenDone, forKey: "revealWhenDone") }
    }

    private init() {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        outputRoot = defaults.string(forKey: "outputRoot").map { URL(fileURLWithPath: $0) } ?? downloads
        revealWhenDone = defaults.object(forKey: "revealWhenDone") as? Bool ?? false
    }
}

/// Where results go. Tools only ever write new files; originals are never modified.
public enum Output {
    public static let appFolderName = "Multitool"

    /// Creates and returns a new dated folder for one run, e.g.
    /// ~/Downloads/Multitool/Compress Video 2026-11-12 14.30.05
    public static func runFolder(for toolName: String, root: URL = AppSettings.shared.outputRoot, now: Date = Date()) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safeName = toolName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let base = root.appendingPathComponent(appFolderName, isDirectory: true)
        var folder = base.appendingPathComponent("\(safeName) \(formatter.string(from: now))", isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = base.appendingPathComponent("\(safeName) \(formatter.string(from: now)) (\(counter))", isDirectory: true)
            counter += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static let reservedLock = NSLock()
    nonisolated(unsafe) private static var reserved = Set<String>()

    /// A URL in `folder` that does not exist yet: "name.ext", then "name 2.ext", "name 3.ext"...
    /// The name is reserved for the life of the process, so two requests never get the same path even
    /// before the first file is written. Nothing is created on disk (callers copy, move, zip or create a
    /// folder at the returned path, which an existing placeholder would break); use `reserveURL` when you
    /// want a placeholder file too.
    public static func uniqueURL(in folder: URL, name: String, ext: String) -> URL {
        let clean = name.replacingOccurrences(of: "/", with: "-")
        func make(_ suffix: String) -> URL {
            let file = clean + suffix
            return ext.isEmpty ? folder.appendingPathComponent(file) : folder.appendingPathComponent(file).appendingPathExtension(ext)
        }
        reservedLock.lock(); defer { reservedLock.unlock() }
        var candidate = make("")
        var counter = 2
        while reserved.contains(candidate.standardizedFileURL.path) || FileManager.default.fileExists(atPath: candidate.path) {
            candidate = make(" \(counter)")
            counter += 1
        }
        reserved.insert(candidate.standardizedFileURL.path)
        return candidate
    }

    /// Like `uniqueURL`, but also creates an empty placeholder file with O_EXCL, so the name is taken on
    /// disk too. The writer must overwrite it (ffmpeg `-y`, atomic writes and `Data.write` all do).
    public static func reserveURL(in folder: URL, name: String, ext: String) -> URL {
        var url = uniqueURL(in: folder, name: name, ext: ext)
        var counter = 2
        while true {
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if fd >= 0 { close(fd); return url }
            guard errno == EEXIST else { return url }   // unwritable folder: the caller's write will report it
            url = uniqueURL(in: folder, name: name + " \(counter)", ext: ext)
            counter += 1
        }
    }

    /// Output URL for `input` in `folder`, keeping the base name and swapping the extension.
    public static func url(for input: URL, in folder: URL, suffix: String = "", ext: String? = nil) -> URL {
        uniqueURL(in: folder, name: input.deletingPathExtension().lastPathComponent + suffix, ext: ext ?? input.pathExtension)
    }

    public static func reveal(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Moves to the Trash (recoverable). Never deletes outright.
    public static func trash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

public enum Files {
    /// Expands folders (recursively, skipping hidden files) and keeps files conforming to any of `types`.
    /// An empty `types` keeps every file. Order of the input is preserved; folder contents are sorted by name.
    public static func expand(_ urls: [URL], types: [UTType]) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            guard accepts(url, types: types), seen.insert(url.standardizedFileURL.path).inserted else { return }
            result.append(url)
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if isDirectory.boolValue && !isPackage {
                let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                let children = (enumerator?.allObjects as? [URL] ?? [])
                    .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                children.forEach(add)
            } else {
                add(url)
            }
        }
        return result
    }

    public static func accepts(_ url: URL, types: [UTType]) -> Bool {
        guard !types.isEmpty else { return true }
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return types.contains { type.conforms(to: $0) }
    }

    public static func size(_ url: URL) -> Int64 {
        // Read from disk directly: URL.resourceValues caches per URL and goes stale after a rewrite.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Open panel. Returns [] if cancelled.
    @MainActor
    public static func pick(types: [UTType] = [], multiple: Bool = true, folders: Bool = false, files: Bool = true) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = folders
        panel.canChooseFiles = files
        if !types.isEmpty { panel.allowedContentTypes = types }
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Save panel. Returns nil if cancelled.
    @MainActor
    public static func pickSaveLocation(suggestedName: String, type: UTType? = nil) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        if let type { panel.allowedContentTypes = [type] }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Running total of bytes saved by compression-style tools, shown on the home screen.
public final class Stats: ObservableObject {
    public static let shared = Stats()
    private let defaults = UserDefaults.standard
    @Published public private(set) var bytesSaved: Int64
    @Published public private(set) var filesProcessed: Int

    private init() {
        bytesSaved = Int64(defaults.integer(forKey: "stats.bytesSaved"))
        filesProcessed = defaults.integer(forKey: "stats.filesProcessed")
    }

    /// Call from tools whose point is making files smaller.
    public func recordSavings(inputBytes: Int64, outputBytes: Int64) {
        DispatchQueue.main.async {
            self.bytesSaved += max(inputBytes - outputBytes, 0)
            self.filesProcessed += 1
            self.defaults.set(Int(self.bytesSaved), forKey: "stats.bytesSaved")
            self.defaults.set(self.filesProcessed, forKey: "stats.filesProcessed")
        }
    }
}
