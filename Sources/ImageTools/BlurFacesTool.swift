import KitCore
import SwiftUI

enum FaceBlur {
    /// Hides every face Vision finds. Returns the image untouched when there are none.
    static func apply(_ image: CGImage, style: CoverStyle, strength: Double) throws -> (image: CGImage, faces: Int) {
        let faces = try VisionOps.faces(in: image)
        guard !faces.isEmpty else { return (image, 0) }
        let regions = ImageOps.pixelRects(faces, width: image.width, height: image.height)
        return (try ImageOps.covering(image, regions: regions, style: style, strength: strength), faces.count)
    }
}

struct BlurFacesTool: View {
    @StateObject private var model = BatchModel()
    @State private var style: CoverStyle = .blur
    @State private var strength = 0.7
    @State private var faceCounts: [URL: Int] = [:]

    var body: some View {
        let style = style, strength = strength
        BatchToolView(
            toolName: "Blur Faces", accepts: ImageCodec.inputTypes, actionTitle: "Blur Faces",
            dropPrompt: "Drop photos or a folder", model: model
        ) {
            OptionsPanel {
                CoverOptions(style: $style, strength: $strength)
                OptionNote("Faces are found on this Mac. Black Box is the safest choice; blur and mosaic can sometimes be partly undone. Photos without faces are copied unchanged.")
                if !faceCounts.isEmpty { OptionNote(summary) }
            }
        } preview: {
            BeforeAfterPreview(url: model.selectedURL, token: "\(style)|\(strength)") { thumbnail in
                try FaceBlur.apply(thumbnail, style: style, strength: strength).image
            }
        } process: { job in
            let (output, faces) = try await offMain { () -> (URL, Int) in
                let source = try ImageCodec.load(job.input)
                let result = try FaceBlur.apply(source.image, style: style, strength: strength)
                guard result.faces > 0 else {
                    let copy = Output.url(for: job.input, in: job.outputFolder)
                    try FileManager.default.copyItem(at: job.input, to: copy)
                    return (copy, 0)
                }
                return (try await saveEdited(result.image, from: source, job: job), result.faces)
            }
            faceCounts[job.input] = faces
            return [output]
        }
    }

    private var summary: String {
        let withFaces = faceCounts.values.filter { $0 > 0 }.count
        let total = faceCounts.values.reduce(0, +)
        return "So far: \(total) face\(total == 1 ? "" : "s") hidden in \(withFaces) of \(faceCounts.count) photo\(faceCounts.count == 1 ? "" : "s")."
    }
}
