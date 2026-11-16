import SwiftUI
import PDFKit
import KitCore

struct FillFormsTool: View {
    @Environment(\.openTool) private var openTool
    @StateObject private var session = PDFSession()
    @State private var fields: [FormField] = []
    @State private var placing = false
    @State private var revision = 0
    @State private var focus: PDFAnnotation?
    @State private var flatten = true
    @State private var added: [PDFAnnotation] = []
    /// Never goes down, so two boxes never share a field name (fields with one name share one value).
    @State private var created = 0

    var body: some View {
        SingleDocumentView(session: session, prompt: "Drop a PDF form") { document in
            VStack(spacing: 8) {
                FormDocumentView(document: document, placing: placing, revision: revision, focus: focus) { page, point in
                    created += 1
                    let box = PDFForms.addTextBox(to: page, at: point, name: "Text Box \(created)")
                    added.append(box)
                    focus = box
                    placing = false
                    reload(document)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    OptionNote(placing ? "Click on the page where the text should go." : "Type into the fields on the page or in the list.")
                    Spacer()
                    Button(placing ? "Cancel" : "Add Text Box") { placing.toggle() }
                        .controlSize(.small)
                }
            }
            .card()
            .task(id: session.url) {
                added = []
                created = 0
                placing = false
                focus = nil
                reload(document)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { _ in revision += 1 }
            .onReceive(NotificationCenter.default.publisher(for: .PDFViewAnnotationHit)) { _ in revision += 1 }
        } sidebar: { document in
            VStack(spacing: Theme.spacing) {
                OptionsPanel("Fields", subtitle: fields.isEmpty ? "This PDF has no fields. Add text boxes to type on it." : "\(fields.count) field\(fields.count == 1 ? "" : "s")") {
                    if !fields.isEmpty {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(fields) { field in row(field, document: document) }
                            }
                        }
                        .frame(maxHeight: 320)
                    }
                }
                OptionsPanel("Export") {
                    Picker("", selection: $flatten) {
                        Text("Flatten").tag(true)
                        Text("Keep Fields Editable").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    OptionNote(flatten ? "Answers become part of the page: they print the same everywhere and cannot be changed."
                                       : "The form stays fillable, with your answers in it.")
                }
                Spacer(minLength: 0)
                ExportCard(session: session, title: flatten ? "Save Flattened PDF" : "Save PDF") {
                    let shouldFlatten = flatten, name = session.baseName
                    session.run(toolName: "Fill & Flatten Forms") { folder, progress in
                        let output = shouldFlatten ? try PDFForms.flattened(document, progress: progress) : document
                        return [try save(output, in: folder, name: "\(name) filled")]
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ field: FormField, document: PDFDocument) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(field.name).font(.callout).lineLimit(1)
                Spacer()
                Text("p. \(field.pageIndex + 1)").font(.caption).foregroundStyle(.secondary)
                if let widget = field.widgets.first, added.contains(where: { $0 === widget }) {
                    Button { remove(widget, document: document) } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove text box")
                }
            }
            control(field)
        }
        .padding(8)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { focus = field.widgets.first }
    }

    @ViewBuilder
    private func control(_ field: FormField) -> some View {
        let _ = revision
        switch field.kind {
        case .text:
            TextField("Answer", text: Binding(get: { PDFForms.text(field) }, set: { PDFForms.setText(field, $0); revision += 1 }))
                .textFieldStyle(.roundedBorder)
        case .checkbox:
            Toggle("Ticked", isOn: Binding(get: { PDFForms.isChecked(field) }, set: { PDFForms.setChecked(field, $0); revision += 1 }))
        case .radio:
            Picker("", selection: Binding(get: { PDFForms.selectedOption(field) }, set: { PDFForms.selectOption(field, $0); revision += 1 })) {
                Text("None").tag("")
                ForEach(field.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        case .choice:
            Picker("", selection: Binding(get: { PDFForms.text(field) }, set: { PDFForms.setText(field, $0); revision += 1 })) {
                Text("None").tag("")
                ForEach(field.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        case .signature:
            HStack {
                OptionNote("Sign with Sign PDF.")
                Spacer()
                Button("Open Sign PDF") { openTool("docs.sign") }.controlSize(.small)
            }
        case .other:
            OptionNote("Button. Nothing to fill in.")
        }
    }

    private func reload(_ document: PDFDocument) {
        fields = PDFForms.fields(in: document)
        revision += 1
    }

    private func remove(_ widget: PDFAnnotation, document: PDFDocument) {
        widget.page?.removeAnnotation(widget)
        added.removeAll { $0 === widget }
        if focus === widget { focus = nil }
        reload(document)
    }
}
