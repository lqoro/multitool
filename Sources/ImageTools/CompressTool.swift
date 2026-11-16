import KitCore
import SwiftUI

enum CompressLevel: String, CaseIterable, Identifiable, Sendable {
    case low = "Low", medium = "Medium", high = "High"

    var id: String { rawValue }

    /// Encoder quality (0...1) for lossy formats.
    var quality: Double {
        switch self {
        case .low: 0.4
        case .medium: 0.62
        case .high: 0.8
        }
    }
}

enum CompressTarget: String, CaseIterable, Identifiable, Sendable {
    case keep = "Keep Format", jpeg = "JPEG", heic = "HEIC"

    var id: String { rawValue }

    func format(for source: ImageFormat?) -> ImageFormat {
        switch self {
        case .keep: ImageFormat.keeping(source)
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }
}

enum Compression {
    /// Re-encodes `url` into `folder`. If the result would not be smaller and the format is unchanged,
    /// the original bytes are copied instead, so a "compressed" copy is never bigger than its source.
    static func compress(_ url: URL, into folder: URL, level: CompressLevel, target: CompressTarget, keepMetadata: Bool) throws -> URL {
        let source = try ImageCodec.load(url)
        let format = target.format(for: source.format)
        let data = try ImageCodec.encode(
            source.image, as: format, quality: level.quality,
            properties: keepMetadata ? ImageCodec.keptMetadata(source.properties) : [:]
        )
        let original = try Data(contentsOf: url)
        // Without metadata the copy must be re-encoded even if bigger, or the metadata would survive.
        let keepsOriginal = format == source.format && keepMetadata && data.count >= original.count
        let output = Output.url(for: url, in: folder, ext: keepsOriginal ? url.pathExtension : format.ext)
        try (keepsOriginal ? original : data).write(to: output, options: .atomic)
        return output
    }
}

struct CompressTool: View {
    @State private var level: CompressLevel = .medium
    @State private var target: CompressTarget = .keep
    @State private var keepMetadata = true

    var body: some View {
        let level = level, target = target, keepMetadata = keepMetadata
        BatchToolView(
            toolName: "Compress Images", accepts: ImageCodec.inputTypes, actionTitle: "Compress",
            dropPrompt: "Drop images or a folder"
        ) {
            OptionsPanel {
                OptionRow("Quality") {
                    Picker("Quality", selection: $level) {
                        ForEach(CompressLevel.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).fixedSize()
                }
                OptionRow("Format") {
                    Picker("Format", selection: $target) {
                        ForEach(CompressTarget.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                }
                OptionRow("Keep metadata") { Toggle("Keep metadata", isOn: $keepMetadata).toggleStyle(.switch) }
                OptionNote("Pixel dimensions stay the same. High looks like the original; Low gives the smallest files. PNG and TIFF are lossless, so pick JPEG or HEIC to shrink those properly.")
            }
        } process: { job in
            try await offMain {
                let output = try Compression.compress(job.input, into: job.outputFolder, level: level, target: target, keepMetadata: keepMetadata)
                Stats.shared.recordSavings(inputBytes: Files.size(job.input), outputBytes: Files.size(output))
                return [output]
            }
        }
    }
}
