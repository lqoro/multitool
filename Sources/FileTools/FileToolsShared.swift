import AppKit
import QuickLookThumbnailing
import SwiftUI
import KitCore

/// Drop target that hands over files and folders exactly as dropped (folders are not expanded).
struct RawDropArea: View {
    let prompt: String
    let symbol: String
    var foldersOnly = false
    let onDrop: ([URL]) -> Void
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(prompt).font(.title3.weight(.medium))
            Text("or click to choose").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .contentShape(Rectangle())
        .onTapGesture { deliver(Files.pick(folders: true, files: !foldersOnly)) }
        .fileDrop(isTargeted: $isTargeted, perform: deliver)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(prompt)
    }

    private func deliver(_ urls: [URL]) {
        let kept = foldersOnly ? urls.filter(FileKind.isFolder) : urls
        if !kept.isEmpty { onDrop(kept) }
    }
}

enum FileKind {
    static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

/// Small Quick Look thumbnail, falling back to the file icon.
struct Thumbnail: View {
    let url: URL
    var side: CGFloat = 34
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: side, height: side),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail
                )
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}


enum SecretPasteboard {
    /// Copies a secret flagged as concealed so clipboard managers skip it (nspasteboard.org convention).
    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}

/// Copy button for a secret; same look as KitCore's CopyButton but concealed.
struct SecretCopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            SecretPasteboard.copy(text)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}
