import KitCore
import SwiftUI

/// Grey checks behind images that may have see-through areas.
struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 8
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.92)))
            var path = Path()
            for row in 0..<Int((size.height / cell).rounded(.up)) {
                for column in 0..<Int((size.width / cell).rounded(.up)) where (row + column) % 2 == 1 {
                    path.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
            context.fill(path, with: .color(Color(white: 0.8)))
        }
    }
}

/// One framed preview image with a caption.
struct PreviewPane: View {
    let caption: String
    let image: CGImage?
    var checkered = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .background { if checkered { Checkerboard() } }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Before/after preview of the selected file. `render` runs off the main thread on a reduced-size
/// copy and is re-run whenever `token` (the tool's options) changes.
struct BeforeAfterPreview<Token: Equatable>: View {
    private struct Key: Equatable {
        let url: URL?
        let token: Token
    }

    let url: URL?
    let token: Token
    var showsBefore = true
    var checkered = false
    var afterCaption: (CGImage) -> String = { "After · \($0.width) × \($0.height)" }
    let render: (CGImage) async throws -> CGImage

    @State private var before: CGImage?
    @State private var after: CGImage?
    @State private var error: String?

    static var thumbnailSize: Int { 900 }

    var body: some View {
        HStack(spacing: Theme.spacing) {
            if let error {
                ErrorBanner(error)
            } else {
                if showsBefore { PreviewPane(caption: "Before", image: before) }
                PreviewPane(caption: after.map(afterCaption) ?? "After", image: after, checkered: checkered)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .card(padding: 10)
        .task(id: Key(url: url, token: token)) { await refresh() }
    }

    private func refresh() async {
        guard let url else { return }
        let render = self.render
        do {
            let thumbnail = try await offMain { try ImageCodec.loadThumbnail(url, maxPixel: Self.thumbnailSize) }
            let result = try await offMain { try await render(thumbnail) }
            guard !Task.isCancelled else { return }
            before = thumbnail
            after = result
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            before = nil
            after = nil
            self.error = error.localizedDescription
        }
    }
}

/// 0...1 slider with a percentage readout, sized for an `OptionRow`.
struct PercentSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1

    var body: some View {
        HStack(spacing: 6) {
            Slider(value: $value, in: range).frame(width: 110)
            Text("\(Int((value * 100).rounded()))%").monospacedDigit().frame(width: 38, alignment: .trailing)
        }
    }
}

/// Style and strength controls shared by the tools that hide parts of an image.
struct CoverOptions: View {
    @Binding var style: CoverStyle
    @Binding var strength: Double

    var body: some View {
        OptionRow("Style") {
            Picker("Style", selection: $style) {
                ForEach(CoverStyle.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
        }
        if style != .blackBox {
            OptionRow("Strength") { PercentSlider(value: $strength) }
        }
    }
}

/// Saves an edited copy of `input` into `folder`, in the source's format when macOS can write it
/// (PNG otherwise), carrying the source metadata over unless told not to.
func saveEdited(_ image: CGImage, from source: LoadedImage, input: URL, folder: URL, keepMetadata: Bool = true) async throws -> URL {
    let format = ImageFormat.keeping(source.format)
    let output = Output.url(for: input, in: folder, ext: format.ext)
    try await ImageCodec.write(image, to: output, as: format, quality: 0.92, properties: keepMetadata ? ImageCodec.keptMetadata(source.properties) : [:])
    return output
}

func saveEdited(_ image: CGImage, from source: LoadedImage, job: BatchJob) async throws -> URL {
    try await saveEdited(image, from: source, input: job.input, folder: job.outputFolder)
}
