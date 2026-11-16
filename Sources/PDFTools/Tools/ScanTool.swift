import SwiftUI
import PDFKit
import KitCore

struct ScanTool: View {
    @StateObject private var session = PDFSession()
    @State private var pages: [ScanPage] = []
    @State private var selection: ScanPage.ID?
    @State private var importing = 0
    @State private var look = ScanLook.color
    @State private var pageSize = ScanPageSize.fit
    @State private var searchable = true

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if pages.isEmpty && importing == 0 {
                    DropZone(types: [.image], prompt: "Drop photos of paper", symbol: "doc.viewfinder") { addPhotos($0) }
                } else {
                    pageStrip
                }
                if let error = session.error { ErrorBanner(error) }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Add pages") {
                    ContinuityCameraButton(title: "Scan with iPhone", onPDF: addScannedPDF, onImage: addPhoto)
                        .frame(height: 28)
                    OptionNote("Your iPhone and Mac need the same Apple Account. You can also drop photos of paper.")
                    Button("Add Photos…") { addPhotos(Files.pick(types: [.image])) }
                }
                OptionsPanel {
                    OptionRow("Look") {
                        Picker("", selection: $look) { ForEach(ScanLook.allCases) { Text($0.title).tag($0) } }.fixedSize()
                    }
                    OptionNote(look == .blackAndWhite ? "Smallest files. Best for plain text." : look == .grayscale ? "Smaller than color, keeps shading." : "Keeps logos and photos.")
                    OptionRow("Page size") {
                        Picker("", selection: $pageSize) { ForEach(ScanPageSize.allCases) { Text($0.title).tag($0) } }.fixedSize()
                    }
                    OptionRow("Make text searchable") { Toggle("", isOn: $searchable).toggleStyle(.switch) }
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Save PDF", disabled: pages.isEmpty || importing > 0,
                           note: importing > 0 ? "Straightening \(importing) page\(importing == 1 ? "" : "s")…" : nil) {
                    let scans = pages, look = look, size = pageSize, searchable = searchable
                    session.run(toolName: "Scan Document") { folder, progress in
                        [try save(try PDFScan.document(scans, look: look, pageSize: size, searchable: searchable, progress: progress),
                                  in: folder, name: "Scan")]
                    }
                }
            }
        }
    }

    private var pageStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pages").font(.headline)
                Text("\(pages.count)").foregroundStyle(.secondary)
                if importing > 0 { ProgressView().controlSize(.small) }
                Spacer()
                Group {
                    Button { turn(-1) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
                    Button { turn(1) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
                    Button { move(-1) } label: { Image(systemName: "arrow.left") }.help("Move earlier")
                    Button { move(1) } label: { Image(systemName: "arrow.right") }.help("Move later")
                    Button(role: .destructive) { pages.removeAll { $0.id == selection }; selection = nil } label: { Image(systemName: "trash") }.help("Remove page")
                }
                .disabled(selection == nil)
                Button("Clear") { pages = []; selection = nil }
            }
            .controlSize(.small)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        VStack(spacing: 4) {
                            Image(decorative: page.image, scale: 1).resizable().scaledToFit()
                                .rotationEffect(.degrees(Double(page.quarterTurns * 90)))
                                .frame(width: 140, height: 170)
                                .padding(6)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selection == page.id ? Color.accentColor : .clear, lineWidth: 2))
                            Text("\(index + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selection = selection == page.id ? nil : page.id }
                    }
                }
                .padding(4)
            }
            OptionNote("Pages are found, cropped and straightened automatically. If no edges are found the whole photo is used.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .fileDrop { addPhotos(Files.expand($0, types: [.image])) }
    }

    private func turn(_ quarter: Int) {
        pages = pages.map { page in
            guard page.id == selection else { return page }
            var turned = page
            turned.quarterTurns = (page.quarterTurns + quarter + 4) % 4
            return turned
        }
    }

    private func move(_ offset: Int) {
        guard let index = pages.firstIndex(where: { $0.id == selection }), pages.indices.contains(index + offset) else { return }
        var reordered = pages
        reordered.swapAt(index, index + offset)
        pages = reordered
    }

    private func addPhotos(_ urls: [URL]) {
        straighten(urls.map { url in { try PDFRender.loadImage(url, maxSide: 4000).image } })
    }

    private func addPhoto(_ image: CGImage) { straighten([{ image }]) }

    /// Straightens photos one after another, so pages keep the order they were added in.
    private func straighten(_ loads: [() throws -> CGImage]) {
        guard !loads.isEmpty else { return }
        importing += loads.count
        Task {
            for load in loads {
                do {
                    let image = try await offMain { try PDFScan.straightened(try load()) }
                    pages.append(ScanPage(image: image))
                } catch {
                    session.error = error.localizedDescription
                }
                importing -= 1
            }
        }
    }

    private func addScannedPDF(_ data: Data) {
        importing += 1
        Task {
            do {
                pages.append(contentsOf: try await offMain { try PDFScan.pages(fromScannedPDF: data) })
            } catch {
                session.error = error.localizedDescription
            }
            importing -= 1
        }
    }
}
