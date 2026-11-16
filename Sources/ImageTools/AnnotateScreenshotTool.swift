import AppKit
import KitCore
import SwiftUI
import UniformTypeIdentifiers

struct AnnotateScreenshotTool: View {
    @State private var base: CGImage?
    @State private var sourceName = "Screenshot"
    @State private var document = AnnotationDocument()
    @State private var undoStack = UndoStack()
    @State private var selection: Annotation.ID?
    @State private var tool: MarkTool = .arrow
    @State private var style = AnnotationStyle()
    @State private var blurStyle: CoverStyle = .blur
    @State private var displayBase: CGImage?
    @State private var saveFormat: ImageFormat = .png
    @State private var error: String?
    @State private var saved: URL?
    @State private var capturing = false

    private var selected: Annotation? { document.annotations.first { $0.id == selection } }

    private var isEditingText: Bool {
        if case .text = selected?.shape { true } else { false }
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let base {
                    toolbar
                    AnnotateCanvas(base: displayBase ?? base, document: document, selection: $selection, tool: $tool,
                                   style: style, blurStyle: blurStyle, commit: commit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .card(padding: 8)
                } else {
                    DropZone(types: [.image], allowsFolders: false, multiple: false, prompt: "Drop a screenshot") { open($0.first) }
                    HStack {
                        Button("Paste Image (⌘V)", action: paste)
                        Button(capturing ? "Capturing…" : "Capture Area", action: capture).disabled(capturing)
                    }
                }
                if let error { ErrorBanner(error) }
            }
        } sidebar: {
            sidebar
        }
        .background {
            // Off while a text mark is being edited so ⌘V pastes text into its field.
            Button("Paste", action: paste).keyboardShortcut("v").hidden().disabled(isEditingText)
            Button("Undo", action: undo).keyboardShortcut("z").hidden().disabled(!undoStack.canUndo)
        }
        .onChange(of: selection) { if let selected { style = selected.style; if case .blur(_, let s) = selected.shape { blurStyle = s } } }
        .onChange(of: style) { restyle { $0.style = style } }
        .onChange(of: blurStyle) {
            restyle { if case .blur(let rect, _) = $0.shape { $0.shape = .blur(rect, blurStyle) } }
        }
        .task(id: document.annotations.filter(\.isBlur)) { await refreshBase() }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            ForEach(MarkTool.allCases) { item in
                Button { tool = item } label: {
                    Image(systemName: item.symbol).frame(width: 26, height: 22)
                }
                .buttonStyle(.borderless)
                .padding(3)
                .background(tool == item ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .help("\(item.title) (\(item.key.uppercased()))")
            }
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!undoStack.canUndo).help("Undo (⌘Z)")
        }
        .card(padding: 6)
    }

    private var sidebar: some View {
        VStack(spacing: Theme.spacing) {
            OptionsPanel(selected == nil ? "Style" : "Selected", subtitle: tool.title) {
                OptionRow("Colour") {
                    ColorPicker("Colour", selection: Binding(get: { style.color.color }, set: { style.color = RGBA($0) }))
                }
                OptionRow("Width") { Slider(value: $style.width, in: 2...24).frame(width: 130) }
                OptionRow("Text size") { Slider(value: $style.fontSize, in: 14...96).frame(width: 130) }
                OptionRow("Shadow") { Toggle("Shadow", isOn: $style.shadow).toggleStyle(.switch) }
                if tool == .blur || selected?.isBlur == true {
                    OptionRow("Blur style") {
                        Picker("Blur style", selection: $blurStyle) {
                            Text("Blur").tag(CoverStyle.blur)
                            Text("Pixelate").tag(CoverStyle.pixelate)
                        }
                        .pickerStyle(.segmented).fixedSize()
                    }
                }
                if let selected, case .text(let point, let text) = selected.shape {
                    TextField("Text", text: Binding(get: { text }, set: { new in
                        commit { doc in
                            if let i = doc.annotations.firstIndex(where: { $0.id == selected.id }) { doc.annotations[i].shape = .text(point, new) }
                        }
                    }))
                    .textFieldStyle(.roundedBorder)
                }
                if document.crop != nil { Button("Remove Crop") { commit { $0.crop = nil } }.controlSize(.small) }
                OptionNote("Shift keeps lines straight and boxes square. Select a mark to move or restyle it; Delete removes it.")
            }
            Spacer(minLength: 0)
            if base != nil { exportCard }
        }
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let thumbnail = displayBase ?? base {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().frame(maxHeight: 90)
                    .frame(maxWidth: .infinity)
                    .onDrag { dragProvider() }
                    .help("Drag into another app")
            }
            if let saved { ResultBanner("Saved \(saved.lastPathComponent)", urls: [saved]) }
            HStack {
                Picker("Format", selection: $saveFormat) {
                    Text("PNG").tag(ImageFormat.png)
                    Text("JPEG").tag(ImageFormat.jpeg)
                }
                .labelsHidden().fixedSize()
                Spacer()
                Button("Copy", action: copyImage)
                Button("Save", action: save).buttonStyle(.borderedProminent)
            }
            Button("Open Another Image") { reset(nil) }.controlSize(.small)
        }
        .card()
    }

    // MARK: Editing

    private func commit(_ change: (inout AnnotationDocument) -> Void) {
        var next = document
        change(&next)
        guard next != document else { return }
        undoStack.push(document)
        document = next
        saved = nil
    }

    private func restyle(_ change: @escaping (inout Annotation) -> Void) {
        guard let id = selection else { return }
        commit { doc in
            if let index = doc.annotations.firstIndex(where: { $0.id == id }) { change(&doc.annotations[index]) }
        }
    }

    private func undo() {
        guard let previous = undoStack.pop() else { return }
        document = previous
        if let selection, !document.annotations.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    private func refreshBase() async {
        guard let base else { return }
        let marks = document.annotations
        do {
            displayBase = try await offMain { try AnnotationRenderer.coveredBase(base, annotations: marks) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Input

    private func reset(_ image: CGImage?) {
        base = image
        displayBase = nil
        document = AnnotationDocument()
        undoStack = UndoStack()
        selection = nil
        saved = nil
        error = nil
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        do {
            reset(try ImageCodec.load(url).image)
            sourceName = url.deletingPathExtension().lastPathComponent
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func paste() {
        guard let image = NSImage(pasteboard: .general), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            if base == nil { error = "There is no image on the clipboard." }
            return
        }
        reset(cg)
        sourceName = "Pasted Image"
    }

    private func capture() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("multitool-capture-\(UUID().uuidString).png")
        capturing = true
        Task {
            defer { capturing = false; try? FileManager.default.removeItem(at: temp) }
            do {
                try await Shell.run("/usr/sbin/screencapture", ["-i", "-x", temp.path])
                // No file means the user pressed Esc.
                guard FileManager.default.fileExists(atPath: temp.path) else { return }
                reset(try ImageCodec.load(temp).image)
                sourceName = "Screenshot"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Output

    private func rendered() -> CGImage? {
        guard let base else { return nil }
        do {
            return try AnnotationRenderer.render(base: base, document: document)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    private func copyImage() {
        guard let image = rendered() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))])
    }

    private func save() {
        guard let image = rendered() else { return }
        do {
            let folder = try Output.runFolder(for: "Annotate Screenshot")
            let url = Output.uniqueURL(in: folder, name: "\(sourceName) annotated", ext: saveFormat.ext)
            try ImageCodec.encode(image, as: saveFormat, quality: 0.92).write(to: url, options: .atomic)
            saved = url
            error = nil
            if AppSettings.shared.revealWhenDone { Output.reveal([url]) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func dragProvider() -> NSItemProvider {
        guard let image = rendered(), let data = try? ImageCodec.encode(image, as: .png) else { return NSItemProvider() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(sourceName) annotated.png")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            self.error = error.localizedDescription
            return NSItemProvider()
        }
        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
    }
}
