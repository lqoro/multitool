import SwiftUI
import KitCore

/// A system-changing step waiting for the user's explicit go-ahead.
struct PendingAction: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmLabel: String
    var isDestructive = true
    let run: () -> Void
}

extension View {
    /// Presents `pending` as an alert that spells out what will happen; nothing runs on Cancel.
    func confirms(_ pending: Binding<PendingAction?>) -> some View {
        alert(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }),
            presenting: pending.wrappedValue
        ) { action in
            Button(action.confirmLabel, role: action.isDestructive ? .destructive : nil) { action.run() }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }
}

/// "Label    value" line used in the info cards.
struct InfoRow: View {
    let label: String
    let value: String
    var tint: Color?

    init(_ label: String, _ value: String, tint: Color? = nil) {
        self.label = label
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(tint ?? .primary).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.callout)
    }
}

/// Centered placeholder for empty and loading states.
struct EmptyState: View {
    let symbol: String
    let title: String
    var detail: String = ""

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.medium))
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum DiskSize {
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    /// Space on disk of one file (0 for folders and symlinks).
    static func ofFile(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    /// Space on disk of a file or of everything inside a folder. Symlinks are not followed.
    static func of(_ url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        guard values.isDirectory == true else { return ofFile(values) }
        var total: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
        while let child = enumerator?.nextObject() as? URL {
            if let childValues = try? child.resourceValues(forKeys: keys), childValues.isDirectory != true {
                total += ofFile(childValues)
            }
        }
        return total
    }
}

/// Moves `urls` to the Trash and returns a message per item that could not be moved.
func trashAll(_ urls: [URL]) -> (trashed: [URL], failures: [String]) {
    var trashed: [URL] = []
    var failures: [String] = []
    for url in urls {
        do {
            try Output.trash(url)
            trashed.append(url)
        } catch {
            failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
    return (trashed, failures)
}
