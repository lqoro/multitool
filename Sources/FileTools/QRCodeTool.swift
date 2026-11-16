import AppKit
import SwiftUI
import KitCore

private enum QRMode: String, CaseIterable, Identifiable {
    case create = "Create", read = "Read"
    var id: String { rawValue }
}

private enum QRKind: String, CaseIterable, Identifiable {
    case link = "Link", text = "Text", wifi = "Wi-Fi"
    var id: String { rawValue }
}

private func qrColor(_ color: Color) -> QRColor {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return QRColor(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent)
}

struct QRCodeTool: View {
    @State private var mode: QRMode = .create
    @State private var kind: QRKind = .link
    @State private var link = ""
    @State private var text = ""
    @State private var ssid = ""
    @State private var password = ""
    @State private var security: WiFiSecurity = .wpa
    @State private var hidden = false
    @State private var correction: QRCorrection = .medium
    @State private var size = 1024
    @State private var foreground = Color.black
    @State private var background = Color.white
    @State private var message: String?
    @State private var error: String?

    private var payload: String {
        switch kind {
        case .link: QRCode.normalizedLink(link)
        case .text: text
        case .wifi: ssid.isEmpty ? "" : QRCode.wifiPayload(WiFiNetwork(ssid: ssid, password: password, security: security, hidden: hidden))
        }
    }

    var body: some View {
        ToolLayout {
            if mode == .create { preview } else { QRReadView() }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Mode", selection: $mode) {
                        ForEach(QRMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if mode == .create { createOptions }
                }
                Spacer(minLength: 0)
                if mode == .create { exportCard }
            }
        }
    }

    // MARK: Create

    private var fg: QRColor { qrColor(foreground) }
    private var bg: QRColor { qrColor(background) }

    private var matrix: Result<QRMatrix, ToolError>? {
        guard !payload.isEmpty else { return nil }
        do { return .success(try QRCode.matrix(for: payload, correction: correction)) }
        catch let failure as ToolError { return .failure(failure) }
        catch { return .failure(ToolError(error.localizedDescription)) }
    }

    @ViewBuilder private var preview: some View {
        VStack {
            switch matrix {
            case .success(let matrix):
                if let image = QRCode.image(matrix, side: 600, foreground: fg, background: bg) {
                    Image(decorative: image, scale: 1)
                        .resizable().interpolation(.none).aspectRatio(1, contentMode: .fit)
                        .padding(16)
                        .accessibilityLabel("QR code preview")
                }
            case .failure(let failure):
                ErrorBanner(failure.message)
            case nil:
                Image(systemName: "qrcode").font(.system(size: 60, weight: .light)).foregroundStyle(.tertiary)
                Text("The code appears here as you type.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    @ViewBuilder private var createOptions: some View {
        Picker("Content", selection: $kind) {
            ForEach(QRKind.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        switch kind {
        case .link:
            TextField("example.com", text: $link)
        case .text:
            TextEditor(text: $text).font(.body).frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.stroke))
        case .wifi:
            TextField("Network name", text: $ssid)
            Picker("Security", selection: $security) {
                ForEach(WiFiSecurity.allCases) { Text($0.title).tag($0) }
            }
            if security != .open { SecureField("Password", text: $password) }
            Toggle("Hidden network", isOn: $hidden)
            if security != .open {
                OptionNote("The code contains the Wi-Fi password. Anyone who gets the PNG, SVG or copied image can read it.")
            }
        }
        OptionRow("Error correction") {
            Picker("Error correction", selection: $correction) {
                ForEach(QRCorrection.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
        }
        OptionRow("Size") {
            Picker("Size", selection: $size) {
                ForEach([256, 512, 1024, 2048], id: \.self) { Text("\($0) px").tag($0) }
            }
            .fixedSize()
        }
        OptionRow("Colour") {
            HStack {
                ColorPicker("Dark", selection: $foreground).labelsHidden()
                ColorPicker("Light", selection: $background).labelsHidden()
                Button("Reset") { foreground = .black; background = .white }.controlSize(.small)
            }
        }
        if fg.contrast(with: bg) < 3 {
            OptionNote("These colours are too close together; many scanners will fail to read the code.")
        } else if (fg.contrast(with: .white) < bg.contrast(with: .white)) {
            OptionNote("A dark code on a light background scans most reliably.")
        }
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message { ResultBanner(message, urls: []) }
            if let error { ErrorBanner(error) }
            HStack {
                Button("Copy Image") { export { try copyImage() } }
                Menu("Export") {
                    Button("PNG…") { export { try save(png: true) } }
                    Button("SVG…") { export { try save(png: false) } }
                }
                .fixedSize()
            }
            .disabled(payload.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func export(_ work: () throws -> String?) {
        do {
            message = try work()
            error = nil
        } catch {
            self.error = error.localizedDescription
            message = nil
        }
    }

    private func currentMatrix() throws -> QRMatrix {
        try QRCode.matrix(for: payload, correction: correction)
    }

    private func copyImage() throws -> String? {
        let matrix = try currentMatrix()
        guard let image = QRCode.image(matrix, side: size, foreground: fg, background: bg) else { throw ToolError("Could not draw the code.") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: size, height: size))])
        return "Image copied."
    }

    private func save(png: Bool) throws -> String? {
        let matrix = try currentMatrix()
        guard let url = Files.pickSaveLocation(suggestedName: png ? "QR Code.png" : "QR Code.svg", type: png ? .png : .svg) else { return nil }
        if png {
            guard let image = QRCode.image(matrix, side: size, foreground: fg, background: bg) else { throw ToolError("Could not draw the code.") }
            try QRCode.pngData(image).write(to: url)
        } else {
            try Data(QRCode.svg(matrix, side: size, foreground: fg, background: bg).utf8).write(to: url)
        }
        return "Saved \(url.lastPathComponent)."
    }
}
