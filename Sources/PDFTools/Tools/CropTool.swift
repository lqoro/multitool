import SwiftUI
import PDFKit
import KitCore

struct CropTool: View {
    @StateObject private var model = BatchModel()
    @State private var rect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @State private var size = CropSize.free
    @State private var scope = CropScope.allPages
    @State private var pageIndex = 0
    @State private var preview: PDFDocument?
    @State private var previewError: String?
    private let boxID = UUID()

    var body: some View {
        BatchToolView(toolName: "Crop PDF", accepts: [.pdf], actionTitle: "Crop", dropPrompt: "Drop PDFs", model: model) {
            OptionsPanel {
                OptionRow("Size") {
                    Picker("", selection: $size) {
                        ForEach(CropSize.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                Button("Trim Margins") { trimShownPage() }.disabled(preview == nil)
                Picker("Pages", selection: $scope) {
                    ForEach(CropScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                OptionNote(scopeNote)
            }
            .onChange(of: size) { applySize() }
        } preview: {
            previewCard
        } process: { job in
            let rect = rect, scope = scope, shown = pageIndex
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "pdf")
            try await offMain {
                let document = try PDFOps.open(job.input)
                let cropped: PDFDocument = switch scope {
                case .allPages: try PDFCrop.cropped(document, to: rect)
                case .shownPage: try PDFCrop.cropped(document, to: rect, onlyPage: shown)
                case .trimEach: try PDFCrop.trimmed(document, progress: job.progress)
                }
                try PDFOps.write(cropped, to: output)
            }
            return [output]
        }
        .task(id: model.selectedURL) { loadPreview() }
    }

    private var scopeNote: String {
        switch scope {
        case .allPages: "The same crop is applied to every page of every file. The page size itself changes."
        case .shownPage: "Only the page shown is cropped (that page number in each file)."
        case .trimEach: "Every page is cut down to its own content, for labels in different places."
        }
    }

    @ViewBuilder private var previewCard: some View {
        VStack(spacing: 8) {
            if let preview, let page = preview.page(at: min(pageIndex, preview.pageCount - 1)) {
                if scope == .trimEach {
                    PageCanvas(page: page, boxes: []) { _, _ in EmptyView() }
                } else {
                    PageCanvas(page: page, boxes: [CanvasBox(id: boxID, rect: rect, keepsAspect: size != .free)], selection: boxID,
                               onChange: { _, new in moveCrop(new) }) { _, _ in
                        Rectangle().fill(Color.accentColor.opacity(0.08))
                            .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 2))
                    }
                }
                HStack {
                    Text(cropSizeText(page)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    PageNavigator(index: $pageIndex, count: preview.pageCount)
                }
            } else if let previewError {
                ErrorBanner(previewError)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
        .layoutPriority(1)
        .card()
    }

    private func cropSizeText(_ page: PDFPage) -> String {
        guard scope != .trimEach else { return "Each page is trimmed to its content" }
        let points = PageGeometry.displaySize(of: page)
        let width = rect.width * points.width / 72, height = rect.height * points.height / 72
        return String(format: "Crop: %.2f × %.2f in", width, height)
    }

    private func loadPreview() {
        pageIndex = 0
        guard let url = model.selectedURL else { preview = nil; return }
        do {
            preview = try PDFOps.open(url)
            previewError = nil
            applySize()
        } catch {
            preview = nil
            previewError = error.localizedDescription
        }
    }

    private func moveCrop(_ new: CGRect) {
        // Resizing by hand leaves the preset size.
        if size != .free, abs(new.width - rect.width) > 0.0001 { size = .free }
        rect = new
    }

    private func applySize() {
        guard let points = size.points, let page = preview?.page(at: min(pageIndex, (preview?.pageCount ?? 1) - 1)) else { return }
        rect = PDFCrop.rect(of: points, centeredOn: CGPoint(x: rect.midX, y: rect.midY), pageSize: PageGeometry.displaySize(of: page))
    }

    private func trimShownPage() {
        guard let preview, let page = preview.page(at: min(pageIndex, preview.pageCount - 1)) else { return }
        do {
            if let content = try PDFCrop.contentBounds(of: page) {
                size = .free
                rect = content
            } else {
                previewError = "This page is blank, so there is nothing to trim to."
            }
        } catch {
            previewError = error.localizedDescription
        }
    }
}
