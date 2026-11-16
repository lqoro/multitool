import KitCore
import SwiftUI

enum FindTarget: String, CaseIterable, Identifiable {
    case faces = "Find Faces", text = "Find Text", contacts = "Find Emails, Phones & Links"
    var id: String { rawValue }
}

enum Redaction {
    /// Regions (0...1 units) Vision finds in `image` for `target`.
    static func find(_ target: FindTarget, in image: CGImage) throws -> [CGRect] {
        switch target {
        case .faces: try VisionOps.faces(in: image)
        case .text: try VisionOps.textLines(in: image).map(\.rect)
        case .contacts: try VisionOps.textLines(in: image).filter { VisionOps.containsContactDetail($0.text) }.map(\.rect)
        }
    }

    static func apply(_ image: CGImage, regions: [CGRect], style: CoverStyle, strength: Double) throws -> CGImage {
        try ImageOps.covering(image, regions: ImageOps.pixelRects(regions, width: image.width, height: image.height), style: style, strength: strength)
    }
}

struct RedactTool: View {
    @State private var urls: [URL] = []
    @State private var current = 0
    @State private var regions: [URL: [CGRect]] = [:]
    @State private var selection: Int?
    @State private var thumbnail: CGImage?
    @State private var preview: CGImage?
    @State private var style: CoverStyle = .blackBox
    @State private var strength = 0.7
    @State private var removeMetadata = true
    @State private var allImages = false
    @State private var busy: String?
    @State private var error: String?
    @State private var result: (message: String, urls: [URL])?

    private var url: URL? { urls.indices.contains(current) ? urls[current] : nil }

    private var currentRegions: Binding<[CGRect]> {
        Binding(get: { url.flatMap { regions[$0] } ?? [] }, set: { if let url { regions[url] = $0 } })
    }

    private struct PreviewKey: Equatable {
        let url: URL?, regions: [CGRect], style: CoverStyle, strength: Double, hasThumbnail: Bool
    }

    var body: some View {
        ToolLayout {
            if urls.isEmpty {
                DropZone(types: ImageCodec.inputTypes, prompt: "Drop photos or screenshots") { add($0) }
            } else {
                VStack(spacing: Theme.spacing) {
                    editor
                    if urls.count > 1 { strip }
                }
            }
        } sidebar: {
            sidebar
        }
        .task(id: url) { await loadThumbnail() }
        .task(id: PreviewKey(url: url, regions: currentRegions.wrappedValue, style: style, strength: strength, hasThumbnail: thumbnail != nil)) {
            await renderPreview()
        }
    }

    private var editor: some View {
        ZStack {
            if let image = preview ?? thumbnail {
                RegionEditor(image: image, regions: currentRegions, selection: $selection)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card(padding: 8)
        .fileDrop { add(Files.expand($0, types: ImageCodec.inputTypes)) }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, item in
                    Button { current = index; selection = nil } label: {
                        VStack(spacing: 2) {
                            Text(item.lastPathComponent).lineLimit(1).truncationMode(.middle).frame(width: 110)
                            Text("\(regions[item]?.count ?? 0) regions").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(6)
                        .background(index == current ? Color.accentColor.opacity(0.18) : Theme.inset, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 52)
    }

    private var sidebar: some View {
        VStack(spacing: Theme.spacing) {
            OptionsPanel {
                CoverOptions(style: $style, strength: $strength)
                OptionRow("Remove location & camera info") { Toggle("Remove metadata", isOn: $removeMetadata).toggleStyle(.switch) }
                OptionNote("Drag over anything to hide it. Drag a box to move it, its edges to resize, Delete to remove. Use Black Box for names and numbers; blur can sometimes be undone.")
            }
            OptionsPanel("Find & Cover") {
                Picker("Scope", selection: $allImages) {
                    Text("This image").tag(false)
                    Text("All images").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                ForEach(FindTarget.allCases) { target in
                    Button(target.rawValue) { find(target) }.frame(maxWidth: .infinity)
                }
                .disabled(urls.isEmpty || busy != nil)
                OptionNote("Text is covered a whole line at a time. Resize a found box to fit a single word.")
            }
            Spacer(minLength: 0)
            if let error { ErrorBanner(error) }
            if let result { ResultBanner(result.message, urls: result.urls) }
            VStack(alignment: .leading, spacing: 8) {
                Text(busy ?? "\(currentRegions.wrappedValue.count) regions on this image").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Clear") { currentRegions.wrappedValue = []; selection = nil }.disabled(currentRegions.wrappedValue.isEmpty)
                    Button("Remove Images") { urls = []; regions = [:]; current = 0; thumbnail = nil; preview = nil; result = nil }
                        .disabled(urls.isEmpty)
                    Spacer()
                    Button("Export Redacted", action: export).buttonStyle(.borderedProminent)
                        .disabled(busy != nil || !regions.values.contains { !$0.isEmpty })
                }
                .controlSize(.small)
            }
            .card()
        }
    }

    private func add(_ new: [URL]) {
        let fresh = new.filter { !urls.contains($0) }
        guard !fresh.isEmpty else { return }
        if urls.isEmpty { current = 0 }
        urls += fresh
    }

    private func loadThumbnail() async {
        thumbnail = nil
        preview = nil
        selection = nil
        guard let url else { return }
        do {
            thumbnail = try await offMain { try ImageCodec.loadThumbnail(url, maxPixel: 1800) }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func renderPreview() async {
        guard let thumbnail else { return }
        let regions = currentRegions.wrappedValue, style = style, strength = strength
        guard !regions.isEmpty else { preview = nil; return }
        let rendered = try? await offMain { try Redaction.apply(thumbnail, regions: regions, style: style, strength: strength) }
        if !Task.isCancelled { preview = rendered }
    }

    private func find(_ target: FindTarget) {
        let targets = allImages ? urls : url.map { [$0] } ?? []
        busy = "Looking…"
        error = nil
        Task {
            var found = 0
            for item in targets {
                do {
                    let rects = try await offMain { try Redaction.find(target, in: try ImageCodec.load(item).image) }
                    regions[item, default: []] += rects
                    found += rects.count
                } catch {
                    self.error = "\(item.lastPathComponent): \(error.localizedDescription)"
                }
            }
            busy = nil
            if found == 0 && error == nil { error = "Nothing found to cover." }
        }
    }

    private func export() {
        let jobs = urls.compactMap { item in regions[item].flatMap { $0.isEmpty ? nil : (item, $0) } }
        let style = style, strength = strength, keepMetadata = !removeMetadata
        busy = "Exporting…"
        error = nil
        result = nil
        Task {
            var written: [URL] = []
            do {
                let folder = try Output.runFolder(for: "Redact Image")
                for (item, rects) in jobs {
                    do {
                        written.append(try await offMain {
                            let source = try ImageCodec.load(item)
                            let covered = try Redaction.apply(source.image, regions: rects, style: style, strength: strength)
                            return try await saveEdited(covered, from: source, input: item, folder: folder, keepMetadata: keepMetadata)
                        })
                    } catch {
                        self.error = "\(item.lastPathComponent): \(error.localizedDescription)"
                    }
                }
                let skipped = urls.count - jobs.count
                if !written.isEmpty {
                    result = ("Saved \(written.count) image\(written.count == 1 ? "" : "s")" + (skipped > 0 ? ", skipped \(skipped) with no regions." : "."), written)
                    if AppSettings.shared.revealWhenDone { Output.reveal(written) }
                } else {
                    try? FileManager.default.removeItem(at: folder)
                }
            } catch {
                self.error = error.localizedDescription
            }
            busy = nil
        }
    }
}
