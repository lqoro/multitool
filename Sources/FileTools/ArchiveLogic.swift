import Foundation
import KitCore

enum ArchiveFormat: String, CaseIterable, Identifiable {
    case zip = "ZIP", tarGz = "TAR.GZ"
    var id: String { rawValue }
    var fileExtension: String { self == .zip ? "zip" : "tar.gz" }
}

enum ZipEncryption: String, CaseIterable, Identifiable {
    case aes256 = "AES-256", zipCrypto = "ZipCrypto"
    var id: String { rawValue }
    var option: String { self == .aes256 ? "zip:encryption=aes256" : "zip:encryption=zipcrypt" }
}

/// What is inside an archive, read without extracting.
struct ArchiveListing: Equatable {
    var names: [String]
    var totalSize: Int64
    var unsafeNames: [String]
    var itemCount: Int { names.count }
}

enum Archive {
    static let bsdtar = "/usr/bin/bsdtar"
    /// bsdtar prompts on a terminal when it needs a password and none was given, and refuses an empty one.
    /// This stand-in keeps it from ever prompting; plain archives ignore it and encrypted ones fail cleanly.
    static let placeholderPassword = "-"

    static let extractableExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "lzma", "zst", "iso", "cpio", "xar", "pkg", "cab", "lha", "lzh", "jar", "war",
    ]

    static func isArchive(_ url: URL) -> Bool { extractableExtensions.contains(url.pathExtension.lowercased()) }

    /// Folder name for an archive's contents: "photos.tar.gz" becomes "photos".
    static func baseName(_ url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        if name.lowercased().hasSuffix(".tar") { name = String(name.dropLast(4)) }
        return name.isEmpty ? url.lastPathComponent : name
    }

    // MARK: Safety

    /// True for members that would land outside their folder: absolute paths or any ".." component.
    static func isUnsafe(_ name: String) -> Bool {
        name.hasPrefix("/") || name.hasPrefix("~") || name.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    /// Member names to hide from the user: Mac leftovers.
    static func isMacLeftover(_ name: String) -> Bool {
        let parts = name.split(separator: "/")
        return parts.contains("__MACOSX") || parts.last == ".DS_Store" || (parts.last?.hasPrefix("._") ?? false)
    }

    /// A zip bomb shows up as a huge expansion, in absolute terms or against the archive size.
    static func expansionWarning(listing: ArchiveListing, archiveSize: Int64) -> String? {
        let gigabyte: Int64 = 1_000_000_000
        if listing.totalSize > 10 * gigabyte {
            return "This archive expands to \(Files.formatBytes(listing.totalSize))."
        }
        if archiveSize > 0, listing.totalSize > 50 * 1_000_000, listing.totalSize / archiveSize > 200 {
            return "This archive is \(Files.formatBytes(archiveSize)) but expands to \(Files.formatBytes(listing.totalSize)), which can be a sign of a zip bomb."
        }
        return nil
    }

    // MARK: Command lines

    static func listArguments(_ archive: URL, verbose: Bool) -> [String] {
        [verbose ? "-tvf" : "-tf", archive.path]
    }

    static func extractArguments(_ archive: URL, into folder: URL, password: String?) -> [String] {
        ["--passphrase", passwordArgument(password), "--no-same-owner", "-xf", archive.path, "-C", folder.path]
    }

    static func createArguments(
        format: ArchiveFormat, output: URL, items: [URL], password: String?, encryption: ZipEncryption
    ) -> [String] {
        var args: [String] = []
        switch format {
        case .zip:
            args += ["--format", "zip"]
            if let password, !password.isEmpty { args += ["--options", encryption.option, "--passphrase", password] }
            args += ["--no-mac-metadata", "--exclude", ".DS_Store", "-cf", output.path]
        case .tarGz:
            args += ["--no-mac-metadata", "--exclude", ".DS_Store", "-czf", output.path]
        }
        for item in items {
            let name = item.lastPathComponent
            args += ["-C", item.deletingLastPathComponent().path, name.hasPrefix("-") ? "./" + name : name]
        }
        return args
    }

    private static func passwordArgument(_ password: String?) -> String {
        guard let password, !password.isEmpty else { return placeholderPassword }
        return password
    }

    // MARK: Parsing

    static func parseNames(_ output: String) -> [String] {
        output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// Sum of the sizes in `bsdtar -tvf` output. Lines that do not parse (odd owner names) are skipped.
    static func parseTotalSize(_ output: String) -> Int64 {
        let pattern = #"^\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s+[A-Za-z]{3}\s+\d+\s+(?:\d{1,2}:\d{2}|\d{4})\s"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        var total: Int64 = 0
        for line in output.split(separator: "\n") where line.first == "-" {
            let text = String(line)
            guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text), let size = Int64(text[range]) else { continue }
            total += size
        }
        return total
    }

    static func message(forFailure text: String, archive: URL, hadPassword: Bool) -> String {
        let lowered = text.lowercased()
        if lowered.contains("passphrase") || lowered.contains("encrypted") {
            return hadPassword
                ? "\(archive.lastPathComponent): the password is wrong, or this archive uses encryption that cannot be opened here."
                : "\(archive.lastPathComponent) needs a password. Enter it in the options and try again."
        }
        return text.isEmpty ? "\(archive.lastPathComponent) could not be read." : text
    }

    // MARK: Running

    static func list(_ archive: URL) async throws -> ArchiveListing {
        let names = parseNames(try await Shell.runChecked(bsdtar, listArguments(archive, verbose: false)).stdout)
        let verbose = try await Shell.run(bsdtar, listArguments(archive, verbose: true)).stdout
        return ArchiveListing(
            names: names, totalSize: parseTotalSize(verbose), unsafeNames: names.filter(isUnsafe)
        )
    }

    /// Unpacks into a new folder in `destination`. Returns that folder and the number of unsafe items dropped.
    static func extract(
        _ archive: URL, into destination: URL, password: String?, skipMacLeftovers: Bool
    ) async throws -> (folder: URL, removed: Int) {
        let folder = Output.uniqueURL(in: destination, name: baseName(archive), ext: "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = try await Shell.run(bsdtar, extractArguments(archive, into: folder, password: password))
        // bsdtar skips unsafe members itself and reports them through a non-zero exit; keep what it did write.
        let wroteSomething = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty == false
        if !result.succeeded && !(wroteSomething && result.stderr.contains("Path contains")) {
            // Our own half-made folder from this run, not user data: removed outright on purpose.
            try? FileManager.default.removeItem(at: folder)
            throw ToolError(message(forFailure: result.errorTail, archive: archive, hadPassword: !(password ?? "").isEmpty))
        }
        var removed = try removeEscapingLinks(in: folder)
        if skipMacLeftovers { removed += try removeMacLeftovers(in: folder) }
        if let quarantine = quarantineValue(of: archive) {
            do { try propagateQuarantine(quarantine, to: folder) } catch {
                // Fail closed. This is the folder this run just created, so deleting it outright is fine.
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
        return (folder, removed)
    }

    static func create(
        format: ArchiveFormat, output: URL, items: [URL], password: String?, encryption: ZipEncryption
    ) async throws {
        let args = createArguments(format: format, output: output, items: items, password: password, encryption: encryption)
        let result = try await Shell.run(bsdtar, args)
        guard result.succeeded else {
            // Our own partial output from this run, not user data: removed outright on purpose.
            try? FileManager.default.removeItem(at: output)
            throw ToolError(result.errorTail.isEmpty ? "The archive could not be created." : result.errorTail)
        }
    }

    // MARK: Clean-up after extracting (only ever inside the new folder)

    /// True when a link at `linkParent` pointing at `target` is absolute or, lexically normalized, leaves `root`.
    /// Purely lexical: the target does not need to exist, so dangling links are judged too.
    static func linkEscapes(target: String, linkParent: URL, root: URL) -> Bool {
        if target.hasPrefix("/") || target.hasPrefix("~") || target.isEmpty { return true }
        let rootParts = normalized(root.path.split(separator: "/").map(String.init))
        let resolved = normalized((linkParent.path + "/" + target).split(separator: "/").map(String.init))
        return !(resolved.count >= rootParts.count && Array(resolved.prefix(rootParts.count)) == rootParts)
    }

    /// Collapses "." and ".." without touching the file system (no symlink resolution).
    private static func normalized(_ parts: [String]) -> [String] {
        var out: [String] = []
        for part in parts {
            if part == "." || part.isEmpty { continue }
            if part == ".." { if !out.isEmpty { out.removeLast() } } else { out.append(part) }
        }
        return out
    }

    /// Symlinks with an absolute target, or one that escapes `folder`, are moved to the Trash whether or not
    /// the target exists. Returns how many.
    static func removeEscapingLinks(in folder: URL) throws -> Int {
        var doomed: [URL] = []
        // Real paths on both sides: the enumerator may report /private/var where the caller said /var.
        let root = folder.resolvingSymlinksInPath()
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true else { continue }
            // An unreadable link cannot be vetted, so it goes too.
            let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "/"
            if linkEscapes(target: target, linkParent: url.deletingLastPathComponent().resolvingSymlinksInPath(), root: root) { doomed.append(url) }
        }
        try doomed.forEach(Output.trash)
        return doomed.count
    }

    // MARK: Quarantine

    static let quarantineAttribute = "com.apple.quarantine"

    static func quarantineValue(of url: URL) -> Data? {
        let size = getxattr(url.path, quarantineAttribute, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, quarantineAttribute, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return read == size ? data : nil
    }

    /// Copies the archive's quarantine flag onto `folder` and everything inside it (symlinks themselves, not targets).
    /// Throws if any item cannot be flagged, so the caller can fail closed.
    static func propagateQuarantine(_ value: Data, to folder: URL) throws {
        var items = [folder]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL { items.append(url) }
        for item in items {
            let status = value.withUnsafeBytes { setxattr(item.path, quarantineAttribute, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
            if status != 0 {
                throw ToolError("Could not copy the download quarantine flag to \(item.lastPathComponent) (\(String(cString: strerror(errno)))). The extracted files were discarded for safety.")
            }
        }
    }

    static func removeMacLeftovers(in folder: URL) throws -> Int {
        var doomed: [URL] = []
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            let name = url.lastPathComponent
            guard name == "__MACOSX" || name == ".DS_Store" || name.hasPrefix("._") else { continue }
            doomed.append(url)
            if name == "__MACOSX" { enumerator?.skipDescendants() }
        }
        for url in doomed where FileManager.default.fileExists(atPath: url.path) { try Output.trash(url) }
        return doomed.count
    }
}
