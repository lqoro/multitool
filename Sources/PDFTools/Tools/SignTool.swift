import SwiftUI
import PDFKit
import KitCore

struct SignTool: View {
    @StateObject private var session = PDFSession()
    @StateObject private var store = SignatureStore()
    @State private var placements: [SignaturePlacement] = []
    @State private var pageIndex = 0
    @State private var selection: UUID?
    @State private var creating = false

    var body: some View {
        SingleDocumentView(session: session) { document in
            VStack(spacing: 10) {
                if let page = document.page(at: min(pageIndex, document.pageCount - 1)) {
                    PageCanvas(
                        page: page,
                        boxes: placements.filter { $0.pageIndex == pageIndex }.map { CanvasBox(id: $0.id, rect: $0.rect, keepsAspect: true) },
                        selection: selection,
                        onSelect: { selection = $0 },
                        onChange: { id, rect in
                            placements = placements.map { placement in
                                guard placement.id == id else { return placement }
                                var moved = placement
                                moved.rect = rect
                                return moved
                            }
                        }
                    ) { box, selected in
                        if let placement = placements.first(where: { $0.id == box.id }) {
                            Image(decorative: placement.image, scale: 1).resizable()
                                .overlay(Rectangle().strokeBorder(selected ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                        }
                    }
                }
                HStack {
                    OptionNote("Drag a signature to move it, or its corners to resize it.")
                    Spacer()
                    PageNavigator(index: $pageIndex, count: document.pageCount)
                }
            }
            .card()
            .task(id: session.url) {
                placements = []
                pageIndex = 0
                selection = nil
            }
            .onDeleteCommand(perform: removeSelected)
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Signatures", subtitle: "Click one to place it on the page shown.") {
                    Button { creating = true } label: { Label("New Signature…", systemImage: "signature") }
                    if !store.saved.isEmpty {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(store.saved) { saved in
                                    Image(decorative: saved.image, scale: 1).resizable().scaledToFit()
                                        .frame(maxWidth: .infinity).frame(height: 54)
                                        .padding(6)
                                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                        .onTapGesture { place(saved.image, in: document) }
                                        .contextMenu {
                                            Button("Delete Signature", role: .destructive) { store.delete(saved) }
                                        }
                                        .help("Click to place. Right-click to delete.")
                                }
                            }
                        }
                        .frame(maxHeight: 240)
                    }
                    if let error = store.error { ErrorBanner(error) }
                }
                if selection != nil {
                    Button("Remove Selected Signature", role: .destructive, action: removeSelected)
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Export Signed PDF", disabled: placements.isEmpty,
                           note: "This places an image of your signature, like signing on paper. It is not a certificate-based digital signature.") {
                    let list = placements, name = session.baseName
                    session.run(toolName: "Sign PDF") { folder, progress in
                        [try save(try PDFSign.signed(document, placements: list, progress: progress), in: folder, name: "\(name) signed")]
                    }
                }
            }
            .sheet(isPresented: $creating) {
                SignatureCreator { image, keep in
                    if keep { store.add(image) }
                    place(image, in: document)
                }
            }
        }
    }

    private func place(_ image: CGImage, in document: PDFDocument) {
        guard let page = document.page(at: min(pageIndex, document.pageCount - 1)) else { return }
        let rect = PDFSign.defaultRect(imageSize: CGSize(width: image.width, height: image.height), pageSize: PageGeometry.displaySize(of: page))
        let placement = SignaturePlacement(pageIndex: pageIndex, rect: rect, image: image)
        placements.append(placement)
        selection = placement.id
    }

    private func removeSelected() {
        guard let selection else { return }
        placements.removeAll { $0.id == selection }
        self.selection = nil
    }
}
