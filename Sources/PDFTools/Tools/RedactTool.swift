import SwiftUI
import PDFKit
import KitCore

struct RedactTool: View {
    @StateObject private var session = PDFSession()
    @State private var redactions: [Redaction] = []
    @State private var pageIndex = 0
    @State private var selection: UUID?
    @State private var term = ""
    @State private var findMessage: String?
    @State private var keepSearchable = true

    var body: some View {
        SingleDocumentView(session: session) { document in
            VStack(spacing: 10) {
                if let page = document.page(at: min(pageIndex, document.pageCount - 1)) {
                    PageCanvas(
                        page: page,
                        boxes: redactions.filter { $0.pageIndex == pageIndex }.map { CanvasBox(id: $0.id, rect: $0.rect) },
                        selection: selection,
                        onDraw: { rect in
                            let new = Redaction(pageIndex: pageIndex, rect: rect)
                            redactions.append(new)
                            selection = new.id
                        },
                        onSelect: { selection = $0 },
                        onChange: { id, rect in
                            redactions = redactions.map { redaction in
                                guard redaction.id == id else { return redaction }
                                var moved = redaction
                                moved.rect = rect
                                return moved
                            }
                        }
                    ) { _, selected in
                        Rectangle().fill(Color.black.opacity(0.85))
                            .overlay(Rectangle().strokeBorder(selected ? Color.red : .clear, lineWidth: 2))
                    }
                }
                HStack {
                    OptionNote("Drag over anything on the page to black it out.")
                    Spacer()
                    PageNavigator(index: $pageIndex, count: document.pageCount)
                }
            }
            .card()
            .task(id: session.url) {
                redactions = []
                pageIndex = 0
                selection = nil
                findMessage = nil
            }
            .onDeleteCommand(perform: deleteSelected)
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Find & Redact") {
                    HStack {
                        TextField("Word or number", text: $term).textFieldStyle(.roundedBorder).onSubmit { findAll(document) }
                        Button("Redact All") { findAll(document) }.disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let findMessage { OptionNote(findMessage) }
                }
                redactionList
                OptionsPanel {
                    OptionRow("Keep the rest of the page searchable") { Toggle("", isOn: $keepSearchable).toggleStyle(.switch) }
                    OptionNote("Redacted pages are saved as images, so the text under each box is gone for good. Document info is removed.")
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: "Export Redacted PDF", disabled: redactions.isEmpty) {
                    let marks = redactions, searchable = keepSearchable, name = session.baseName
                    session.run(toolName: "Redact PDF") { folder, progress in
                        [try save(try PDFRedact.apply(marks, to: document, keepSearchable: searchable, progress: progress),
                                  in: folder, name: "\(name) redacted")]
                    }
                }
            }
        }
    }

    private var redactionList: some View {
        OptionsPanel("Redactions", subtitle: redactions.isEmpty ? "None yet" : "\(redactions.count) box\(redactions.count == 1 ? "" : "es")") {
            if !redactions.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(redactions.sorted { $0.pageIndex < $1.pageIndex }) { redaction in
                            HStack {
                                Text("Page \(redaction.pageIndex + 1)").monospacedDigit()
                                Text(redaction.match.map { "“\($0)”" } ?? "Area").foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Button { redactions.removeAll { $0.id == redaction.id } } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                                    .accessibilityLabel("Remove redaction")
                            }
                            .font(.callout)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(selection == redaction.id ? Color.accentColor.opacity(0.15) : Theme.inset, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                pageIndex = redaction.pageIndex
                                selection = redaction.id
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
                Button("Remove All") { redactions = []; selection = nil }.controlSize(.small)
            }
        }
    }

    private func deleteSelected() {
        guard let selection else { return }
        redactions.removeAll { $0.id == selection }
        self.selection = nil
    }

    private func findAll(_ document: PDFDocument) {
        let found = PDFRedact.find(term, in: document)
        let fresh = found.filter { match in !redactions.contains { $0.pageIndex == match.pageIndex && $0.rect == match.rect } }
        redactions.append(contentsOf: fresh)
        if found.isEmpty {
            findMessage = "No matches. Scanned pages have no text to search; drag boxes over them instead."
        } else {
            let pages = Set(found.map(\.pageIndex)).count
            findMessage = "Covered \(found.count) match\(found.count == 1 ? "" : "es") on \(pages) page\(pages == 1 ? "" : "s")."
            if let first = fresh.first { pageIndex = first.pageIndex }
        }
    }
}
