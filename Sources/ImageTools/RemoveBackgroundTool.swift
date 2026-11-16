import KitCore
import SwiftUI

enum BackgroundRemoval {
    /// Cuts out the subject. `background` nil leaves it transparent; otherwise it is filled.
    static func apply(_ image: CGImage, background: RGBA?, cropToSubject: Bool) throws -> CGImage {
        let cutout = try VisionOps.cutout(image, cropToSubject: cropToSubject)
        guard let background else { return cutout }
        return try ImageOps.flatten(cutout, onto: background)
    }
}

struct RemoveBackgroundTool: View {
    private enum Fill: String, CaseIterable, Identifiable {
        case transparent = "Transparent", white = "White", color = "Colour"
        var id: String { rawValue }
    }

    @StateObject private var model = BatchModel()
    @State private var fill: Fill = .transparent
    @State private var customColor = Color(.sRGB, red: 0.2, green: 0.5, blue: 0.95)
    @State private var cropToSubject = false

    private var background: RGBA? {
        switch fill {
        case .transparent: nil
        case .white: .white
        case .color: RGBA(customColor)
        }
    }

    var body: some View {
        let background = background, cropToSubject = cropToSubject
        BatchToolView(
            toolName: "Remove Background", accepts: ImageCodec.inputTypes, actionTitle: "Remove Background",
            dropPrompt: "Drop photos or a folder", model: model
        ) {
            OptionsPanel {
                OptionRow("Background") {
                    Picker("Background", selection: $fill) {
                        ForEach(Fill.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                }
                if fill == .color {
                    OptionRow("Colour") { ColorPicker("Colour", selection: $customColor, supportsOpacity: false) }
                }
                OptionRow("Crop to subject") { Toggle("Crop to subject", isOn: $cropToSubject).toggleStyle(.switch) }
                OptionNote("The subject is found on this Mac. Results are PNG files so see-through areas are kept. A photo with no clear subject is marked as failed and the rest carry on.")
            }
        } preview: {
            BeforeAfterPreview(url: model.selectedURL, token: "\(String(describing: background))|\(cropToSubject)", checkered: true) { thumbnail in
                try BackgroundRemoval.apply(thumbnail, background: background, cropToSubject: cropToSubject)
            }
        } process: { job in
            try await offMain {
                let source = try ImageCodec.load(job.input)
                let result = try BackgroundRemoval.apply(source.image, background: background, cropToSubject: cropToSubject)
                let output = Output.url(for: job.input, in: job.outputFolder, ext: ImageFormat.png.ext)
                try await ImageCodec.write(result, to: output, as: .png)
                return [output]
            }
        }
    }
}
