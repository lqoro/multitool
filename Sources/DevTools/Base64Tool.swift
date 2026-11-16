import SwiftUI
import KitCore
import UniformTypeIdentifiers

struct Base64View: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case encode = "Encode", decode = "Decode"
        var id: String { rawValue }
    }

    @State private var mode = Mode.encode
    @State private var input = ""
    @State private var fileURL: URL?
    @State private var fileData: Data?
    @State private var urlSafe = false
    @State private var wrap = 0
    @State private var message: String?
    @State private var loadError: String?

    private var encodeSource: Data? { fileData ?? (input.isEmpty ? nil : Data(input.utf8)) }

    private var encoded: String? {
        encodeSource.map { Base64Codec.encode($0, urlSafe: urlSafe, wrap: wrap) }
    }

    private var decoded: Result<Base64Codec.Decoded, Base64Codec.DecodeError>? {
        input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Base64Codec.decode(input)
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                inputArea
                outputArea
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Mode", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden()
                    if mode == .encode {
                        OptionRow("URL-safe") { Toggle("URL-safe", isOn: $urlSafe).toggleStyle(.switch) }
                        OptionRow("Wrap lines") {
                            Picker("Wrap lines", selection: $wrap) {
                                Text("Off").tag(0); Text("64 (PEM)").tag(64); Text("76 (MIME)").tag(76)
                            }
                        }
                        Button("Encode a File…") { if let url = Files.pick(multiple: false).first { loadFile(url) } }
                        OptionNote("URL-safe uses - and _ and drops the = padding, as in JWTs.")
                    } else {
                        OptionNote("Decoding accepts standard and URL-safe Base64, with or without padding or a data: prefix.")
                    }
                }
                if let loadError { ErrorBanner(loadError) }
                if let message { OptionNote(message) }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var inputArea: some View {
        if let fileURL, mode == .encode {
            DevCard(title: "File") {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: fileURL.path)).resizable().frame(width: 32, height: 32)
                    VStack(alignment: .leading) {
                        Text(fileURL.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(Files.formatBytes(Int64(fileData?.count ?? 0))).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") { self.fileURL = nil; fileData = nil }
                }
            }
        } else {
            DevInputCard(
                title: mode == .encode ? "Text to encode" : "Base64 to decode", text: $input,
                highlights: mode == .decode ? errorHighlight : [],
                placeholder: mode == .encode ? "Type or paste text, or drop a file" : "Paste Base64",
                fileTypes: mode == .encode ? [] : [.text], loadError: $loadError
            )
            .fileDrop { urls in if mode == .encode, let url = urls.first { loadFile(url) } }
        }
    }

    private var errorHighlight: [HighlightTextView.Highlight] {
        guard case .failure(let error)? = decoded, let position = error.position else { return [] }
        let range = TextPosition.range(line: 1, column: position, in: input.replacingOccurrences(of: "\n", with: " "))
        return [.init(range: range, color: NSColor.systemRed.withAlphaComponent(0.4))]
    }

    @ViewBuilder private var outputArea: some View {
        if mode == .encode {
            TextPane("Base64", text: .constant(encoded ?? ""), editable: false, placeholder: "The encoded text appears here") {
                if let data = encodeSource {
                    Button("Copy Data URI") { Output.copy(Base64Codec.dataURI(data, mimeType: mimeType)) }
                }
            }
        } else {
            switch decoded {
            case .success(let result)?: decodedView(result)
            case .failure(let error)?:
                VStack { ErrorBanner(error.message); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case nil:
                TextPane("Decoded", text: .constant(""), editable: false, placeholder: "The decoded result appears here")
            }
        }
    }

    @ViewBuilder private func decodedView(_ result: Base64Codec.Decoded) -> some View {
        let image = NSImage(data: result.data)
        let text = image == nil ? String(data: result.data, encoding: .utf8) : nil
        if let image {
            DevCard(title: "Image · \(Files.formatBytes(Int64(result.data.count)))") {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack { Spacer(); Button("Save File…") { save(result.data, name: "decoded") } }
            }
        } else if let text {
            TextPane("Decoded text", text: .constant(text), editable: false) {
                Button("Save File…") { save(result.data, name: "decoded.txt") }
            }
        } else {
            DevCard(title: "Binary data") {
                Text("\(Files.formatBytes(Int64(result.data.count))) that is not text or an image.").foregroundStyle(.secondary)
                Button("Save File…") { save(result.data, name: "decoded.bin") }
                Spacer()
            }
        }
    }

    private var mimeType: String {
        guard let fileURL else { return "text/plain" }
        return UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    private func loadFile(_ url: URL) {
        guard Files.size(url) <= 100_000_000 else { loadError = "\(url.lastPathComponent) is larger than 100 MB."; return }
        do {
            fileData = try Data(contentsOf: url)
            fileURL = url
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save(_ data: Data, name: String) {
        do {
            if let url = try DevFiles.save(data, suggestedName: name) { message = "Saved \(url.lastPathComponent)." }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
