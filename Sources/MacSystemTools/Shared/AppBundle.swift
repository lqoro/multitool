import SwiftUI
import KitCore
import UniformTypeIdentifiers

/// An application on disk, identified by its Info.plist.
struct AppBundle: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?

    var id: String { url.path }

    init(url: URL, info: [String: Any]) {
        self.url = url
        let fallback = url.deletingPathExtension().lastPathComponent
        name = (info["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? fallback
        bundleID = (info["CFBundleIdentifier"] as? String).flatMap { AppBundle.isValidBundleID($0) ? $0 : nil }
        version = info["CFBundleShortVersionString"] as? String
    }

    /// Reads `Contents/Info.plist`. A bundle without a readable plist still loads, with no bundle id.
    init?(url: URL) {
        guard url.pathExtension.lowercased() == "app" else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        let plist = url.appendingPathComponent("Contents/Info.plist")
        let info = (try? Data(contentsOf: plist))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        self.init(url: url, info: info)
    }

    /// Bundle ids are passed to command-line tools, so only the documented character set is accepted.
    static func isValidBundleID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 255 && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "." || $0 == "-" || $0 == "_" }
    }

    static var standardFolders: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
    }

    /// Apps directly inside `folders`, sorted by name.
    static func installed(in folders: [URL] = standardFolders) -> [AppBundle] {
        var seen = Set<String>()
        var apps: [AppBundle] = []
        for folder in folders {
            let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for child in children {
                guard let app = AppBundle(url: child), seen.insert(child.resolvingSymlinksInPath().path).inserted else { continue }
                apps.append(app)
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @MainActor
    static func pick() -> AppBundle? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return AppBundle(url: url)
    }
}

/// App icon, name and bundle id on one line.
struct AppHeader: View {
    let app: AppBundle

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.title3.weight(.semibold)).lineLimit(1)
                Text(app.bundleID ?? "No bundle identifier").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                Text(app.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Drop target for a single app that also offers a picker.
struct AppDropZone: View {
    let prompt: String
    let onPick: (AppBundle) -> Void

    var body: some View {
        DropZone(types: [.applicationBundle], allowsFolders: false, multiple: false, prompt: prompt, symbol: "app.dashed") { urls in
            if let url = urls.first, let app = AppBundle(url: url) { onPick(app) }
        }
    }
}
