import SwiftUI
import CoreLocation
import KitCore

@MainActor
final class WiFiModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var ssid = ""
    @Published var password = ""
    @Published var security: WiFiSecurity = .wpa
    @Published private(set) var saved: [SavedNetwork] = []
    @Published private(set) var isFetching = false
    @Published private(set) var locationDenied = false
    @Published private(set) var savedFile: URL?
    @Published var error: String?
    private let location = CLLocationManager()
    private var wantsCurrentNetwork = false

    override init() {
        super.init()
        location.delegate = self
        saved = WiFi.savedNetworks()
    }

    var payload: String? {
        let name = ssid.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, security == .open || !password.isEmpty else { return nil }
        return WiFi.qrPayload(ssid: name, password: password, security: security)
    }

    func select(_ network: SavedNetwork) {
        ssid = network.ssid
        security = network.security
        password = ""
        error = nil
        savedFile = nil
    }

    /// macOS only reveals the network name to apps with Location permission, so ask first if needed.
    func useCurrentNetwork() {
        error = nil
        switch location.authorizationStatus {
        case .notDetermined:
            wantsCurrentNetwork = true
            location.requestWhenInUseAuthorization()
        case .denied, .restricted:
            locationDenied = true
        default:
            locationDenied = false
            if let network = WiFi.currentNetwork() {
                select(network)
            } else {
                error = "This Mac is not connected to a Wi-Fi network, or macOS would not share its name."
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard wantsCurrentNetwork, manager.authorizationStatus != .notDetermined else { return }
            wantsCurrentNetwork = false
            useCurrentNetwork()
        }
    }

    func revealPassword() {
        let name = ssid.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isFetching else { return }
        isFetching = true
        error = nil
        Task {
            defer { isFetching = false }
            do {
                password = try await WiFi.fetchPassword(ssid: name)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func savePNG() {
        guard let payload else { return }
        do {
            guard let image = WiFi.qrImage(payload: payload), let data = WiFi.pngData(image) else {
                throw ToolError("Could not draw the QR code.")
            }
            let folder = try Output.runFolder(for: "Wi-Fi QR")
            let file = Output.uniqueURL(in: folder, name: "Wi-Fi \(ssid)", ext: "png")
            try data.write(to: file)
            savedFile = file
        } catch {
            self.error = error.localizedDescription
        }
    }

    func openLocationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct WiFiView: View {
    @StateObject private var model = WiFiModel()

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = model.error { ErrorBanner(error) }
                if let file = model.savedFile { ResultBanner("Saved \(file.lastPathComponent)", urls: [file]) }
                qrCard
            }
        } sidebar: {
            OptionsPanel("Network") {
                HStack {
                    Button("Use Current Network") { model.useCurrentNetwork() }
                    Spacer()
                    Menu("Saved") {
                        ForEach(model.saved) { network in
                            Button(network.ssid) { model.select(network) }
                        }
                    }
                    .fixedSize()
                    .disabled(model.saved.isEmpty)
                }
                .controlSize(.small)
                TextField("Network name", text: $model.ssid).textFieldStyle(.roundedBorder)
                Picker("Security", selection: $model.security) {
                    ForEach(WiFiSecurity.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                if model.locationDenied {
                    OptionNote("Location access is off for Multitool, so macOS hides the current network's name. Type the name, pick a saved network, or allow Location.")
                    Button("Open Location Settings") { model.openLocationSettings() }.controlSize(.small)
                }
            }
            if model.security != .open {
                OptionsPanel("Password") {
                    TextField("Password", text: $model.password)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    HStack {
                        Button(model.isFetching ? "Waiting for macOS…" : "Show Saved Password") { model.revealPassword() }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.ssid.trimmingCharacters(in: .whitespaces).isEmpty || model.isFetching)
                        Spacer()
                        SecretCopyButton(text: model.password).disabled(model.password.isEmpty)
                    }
                    .controlSize(.small)
                    OptionNote("macOS asks for an administrator name and password before it hands over a saved Wi-Fi password. Multitool never sees what you type there, and the password is not stored.")
                }
            }
        }
    }

    private var qrCard: some View {
        VStack(spacing: 12) {
            if let payload = model.payload, let image = WiFi.qrImage(payload: payload, side: 720) {
                Image(decorative: image, scale: 1)
                    .resizable().interpolation(.none).scaledToFit()
                    .frame(maxWidth: 340, maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("QR code to join \(model.ssid)")
                Text(model.ssid).font(.title3.weight(.semibold))
                Text("Point a phone camera at the code to join.").font(.callout).foregroundStyle(.secondary)
                Button("Save PNG") { model.savePNG() }
                Text("The code contains the Wi-Fi password. A saved PNG lets anyone who gets the file read it.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Image(systemName: "qrcode").font(.system(size: 60, weight: .ultraLight)).foregroundStyle(.secondary)
                Text(model.security == .open ? "Choose a network to make its QR code" : "Choose a network and reveal its password to make a QR code")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}


/// Copy button for a secret: marks the clipboard entry concealed (nspasteboard.org) so clipboard managers skip it.
struct SecretCopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            let board = NSPasteboard.general
            board.clearContents()
            board.setString(text, forType: .string)
            board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}
