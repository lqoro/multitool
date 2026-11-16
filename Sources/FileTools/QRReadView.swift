import AppKit
import SwiftUI
import KitCore

private struct ReadResult: Identifiable {
    let id = UUID()
    let file: URL
    var codes: [DetectedCode] = []
    var error: String?
}

/// Read mode: drop images, list every code Vision finds.
struct QRReadView: View {
    @State private var results: [ReadResult] = []
    @State private var isReading = false

    var body: some View {
        Group {
            if results.isEmpty {
                DropZone(types: [.image], prompt: "Drop images with QR codes or barcodes", symbol: "qrcode.viewfinder") { read($0) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Codes found").font(.headline)
                        if isReading { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("Add Images…") { read(Files.expand(Files.pick(types: [.image], folders: true), types: [.image])) }
                        Button("Clear") { results = [] }
                    }
                    .controlSize(.small)
                    List(results) { result in
                        Section(result.file.lastPathComponent) {
                            if let error = result.error {
                                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                            } else if result.codes.isEmpty {
                                Text("No QR code or barcode found.").foregroundStyle(.secondary)
                            }
                            ForEach(result.codes) { code in codeRow(code) }
                        }
                    }
                    .listStyle(.inset).scrollContentBackground(.hidden)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card()
                .fileDrop { read(Files.expand($0, types: [.image])) }
            }
        }
    }

    private func codeRow(_ code: DetectedCode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(code.kind).font(.caption).foregroundStyle(.secondary)
            Text(code.payload).textSelection(.enabled).lineLimit(6)
            HStack {
                CopyButton("Copy", text: code.payload)
                if let url = QRCode.webURL(code.payload) {
                    Button("Open Link") { NSWorkspace.shared.open(url) }
                }
                if let network = QRCode.parseWiFi(code.payload) {
                    CopyButton("Copy Network Name", text: network.ssid)
                    if !network.password.isEmpty { SecretCopyButton(title: "Copy Wi-Fi Password", text: network.password) }
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func read(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isReading = true
        Task {
            for url in urls {
                let result = await Task.detached(priority: .userInitiated) { () -> ReadResult in
                    var result = ReadResult(file: url)
                    do {
                        result.codes = try QRCode.detect(in: QRCode.loadImage(url))
                    } catch {
                        result.error = error.localizedDescription
                    }
                    return result
                }.value
                results.append(result)
            }
            isReading = false
        }
    }
}
