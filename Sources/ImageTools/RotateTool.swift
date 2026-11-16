import KitCore
import SwiftUI

struct RotateTool: View {
    @StateObject private var model = BatchModel()
    @State private var turn = Turn.identity

    var body: some View {
        let turn = turn
        BatchToolView(
            toolName: "Rotate Images", accepts: ImageCodec.inputTypes, actionTitle: "Rotate",
            dropPrompt: "Drop images or a folder", canRun: !turn.isIdentity, model: model
        ) {
            OptionsPanel {
                HStack {
                    button("Left", symbol: "rotate.left") { $0.rotatedLeft() }
                    button("Right", symbol: "rotate.right") { $0.rotatedRight() }
                }
                HStack {
                    button("Flip Horizontal", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { $0.flippedHorizontally() }
                    button("Flip Vertical", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down") { $0.flippedVertically() }
                }
                OptionRow("Result") { Text(turn.summary).multilineTextAlignment(.trailing) }
                Button("Reset") { self.turn = .identity }.controlSize(.small).disabled(turn.isIdentity)
                OptionNote("Quarter turns and flips move pixels without resampling. JPEG and HEIC copies are encoded again at high quality.")
            }
        } preview: {
            BeforeAfterPreview(url: model.selectedURL, token: turn) { thumbnail in
                try ImageOps.turned(thumbnail, by: turn)
            }
        } process: { job in
            try await offMain {
                let source = try ImageCodec.load(job.input)
                let result = try ImageOps.turned(source.image, by: turn)
                return [try await saveEdited(result, from: source, job: job)]
            }
        }
    }

    private func button(_ title: String, symbol: String, change: @escaping (Turn) -> Turn) -> some View {
        Button { turn = change(turn) } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity)
        }
    }
}
