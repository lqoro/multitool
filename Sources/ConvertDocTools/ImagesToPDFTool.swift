import SwiftUI
import KitCore

struct ImagesToPDFView: View {
    @State private var options = ImagesPDFOptions()

    private static let margins: [(String, CGFloat)] = [("None", 0), ("Small", 18), ("Medium", 36), ("Large", 54)]

    var body: some View {
        BatchToolView(toolName: "Images to PDF", accepts: [.image], actionTitle: "Create PDF", minimumFiles: 1, dropPrompt: "Drop images here") {
            OptionsPanel {
                OptionRow("Page size") {
                    Picker("Page size", selection: $options.pageSize) {
                        ForEach(ImagePageSize.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .frame(width: 130)
                }
                OptionRow("Orientation") {
                    Picker("Orientation", selection: $options.orientation) {
                        ForEach(PageOrientation.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .frame(width: 130)
                    .disabled(options.pageSize == .fit)
                }
                OptionRow("Margin") {
                    Picker("Margin", selection: $options.margin) {
                        ForEach(Self.margins, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .frame(width: 130)
                }
                OptionRow("Fill the page") { Toggle("", isOn: $options.fill) }
                OptionNote("Pages follow the list order. With Fit the image, each page takes its image's shape; otherwise images are scaled to the page (Fill the page crops the overflow).")
            }
        } processAll: { [options] images, folder, progress in
            let name = images.count == 1 ? images[0].deletingPathExtension().lastPathComponent : "Images"
            let target = Output.uniqueURL(in: folder, name: name, ext: "pdf")
            try await offMain { try ImagesToPDF.makePDF(from: images, options: options, to: target, progress: progress) }
            return [target]
        }
    }
}
