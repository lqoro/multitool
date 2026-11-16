import KitCore
import SwiftUI

struct ResizeTool: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case percentage = "Percentage", longestSide = "Longest Side", size = "Size"
        var id: String { rawValue }
    }

    @StateObject private var model = BatchModel()
    @State private var kind: Kind = .percentage
    @State private var percent = 50.0
    @State private var longestSide = 1920
    @State private var width = 1080
    @State private var height = 1080
    @State private var keepProportions = true
    @State private var enlarge = false

    private var mode: ResizeMode {
        switch kind {
        case .percentage: .percentage(percent)
        case .longestSide: .longestSide(longestSide)
        case .size: .exact(width: width, height: height, keepProportions: keepProportions)
        }
    }

    private var problem: String? {
        switch kind {
        case .percentage: (1...1000).contains(percent) ? nil : "Enter a percentage from 1 to 1000."
        case .longestSide: (1...30000).contains(longestSide) ? nil : "Enter a side length from 1 to 30000 pixels."
        case .size: (1...30000).contains(width) && (1...30000).contains(height) ? nil : "Enter a width and height from 1 to 30000 pixels."
        }
    }

    var body: some View {
        let mode = mode, enlarge = enlarge
        BatchToolView(
            toolName: "Resize Images", accepts: ImageCodec.inputTypes, actionTitle: "Resize",
            dropPrompt: "Drop images or a folder", canRun: problem == nil, model: model
        ) {
            OptionsPanel {
                OptionRow("Resize by") {
                    Picker("Resize by", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                }
                switch kind {
                case .percentage:
                    OptionRow("Percent") { numberField($percent, format: .number) }
                case .longestSide:
                    OptionRow("Pixels") { numberField($longestSide, format: .number.grouping(.never)) }
                case .size:
                    OptionRow("Width") { numberField($width, format: .number.grouping(.never)) }
                    OptionRow("Height") { numberField($height, format: .number.grouping(.never)) }
                    OptionRow("Keep proportions") { Toggle("Keep proportions", isOn: $keepProportions).toggleStyle(.switch) }
                }
                if kind != .percentage {
                    OptionRow("Enlarge smaller images") { Toggle("Enlarge smaller images", isOn: $enlarge).toggleStyle(.switch) }
                }
                if let problem { ErrorBanner(problem) }
                OptionNote(note)
            }
        } preview: {
            sizePreview
        } process: { job in
            try await offMain {
                let source = try ImageCodec.load(job.input)
                let size = ImageOps.targetSize(width: source.image.width, height: source.image.height, mode: mode, enlarge: enlarge)
                let result = try ImageOps.resized(source.image, width: size.width, height: size.height)
                return [try await saveEdited(result, from: source, job: job)]
            }
        }
    }

    private func numberField<Value, Format: ParseableFormatStyle>(_ value: Binding<Value>, format: Format) -> some View
    where Format.FormatInput == Value, Format.FormatOutput == String {
        TextField("", value: value, format: format)
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 80)
    }

    private var note: String {
        switch kind {
        case .percentage: "100 keeps the size; 50 halves the width and height."
        case .longestSide: "Each image is scaled so its longer edge matches, landscape or portrait."
        case .size: keepProportions ? "Images are fitted inside this box without distortion." : "Images are stretched to exactly this size."
        }
    }

    /// "4032 × 3024 → 1920 × 1440" for the selected file.
    @ViewBuilder private var sizePreview: some View {
        if let url = model.selectedURL, let original = ImageCodec.uprightSize(of: url) {
            let target = ImageOps.targetSize(width: original.width, height: original.height, mode: mode, enlarge: enlarge)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text("\(original.width) × \(original.height)  →  \(target.width) × \(target.height)")
                    .font(.title3.weight(.semibold)).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 10)
        }
    }
}
