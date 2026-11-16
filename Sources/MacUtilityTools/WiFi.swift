import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreWLAN
import KitCore

enum WiFiSecurity: String, CaseIterable, Identifiable {
    case wpa = "WPA", wep = "WEP", open = "nopass"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .wpa: "WPA / WPA2 / WPA3"
        case .wep: "WEP"
        case .open: "None (open network)"
        }
    }

    init(_ security: CWSecurity) {
        switch security {
        case .none, .OWE, .oweTransition: self = .open
        case .WEP, .dynamicWEP: self = .wep
        default: self = .wpa
        }
    }
}

struct SavedNetwork: Identifiable, Hashable {
    let ssid: String
    let security: WiFiSecurity
    var id: String { ssid }
}

enum WiFi {
    static let securityTool = "/usr/bin/security"

    /// Escapes the characters that are special inside a WIFI: QR payload.
    static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            if #"\;,":"#.contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// The text phones understand as "join this network", e.g. `WIFI:T:WPA;S:Home;P:secret;;`.
    static func qrPayload(ssid: String, password: String, security: WiFiSecurity, hidden: Bool = false) -> String {
        var payload = "WIFI:T:\(security.rawValue);S:\(escape(ssid));"
        if security != .open { payload += "P:\(escape(password));" }
        if hidden { payload += "H:true;" }
        return payload + ";"
    }

    /// Arguments that ask the keychain for a saved Wi-Fi password. macOS shows its own admin prompt.
    static func passwordArguments(ssid: String) -> [String] {
        ["find-generic-password", "-D", "AirPort network password", "-a", ssid, "-w"]
    }

    /// Turns the outcome of the keychain lookup into a password or a readable error.
    static func password(from result: ProcessResult, ssid: String) throws -> String {
        if result.succeeded {
            let password = result.stdout.trimmingCharacters(in: .newlines)
            guard !password.isEmpty else { throw ToolError("The keychain entry for “\(ssid)” has no password.") }
            return password
        }
        switch result.status {
        case 44: throw ToolError("No saved password for “\(ssid)” in this Mac's keychain. Networks synced only through iCloud Keychain can't be read this way.")
        case 128: throw ToolError("The password prompt was cancelled.")
        case 51: throw ToolError("macOS did not accept the administrator name or password.")
        default: throw ToolError("macOS would not release the password (security exit \(result.status)). \(result.errorTail)")
        }
    }

    static func fetchPassword(ssid: String) async throws -> String {
        let result = try await Shell.run(securityTool, passwordArguments(ssid: ssid))
        return try password(from: result, ssid: ssid)
    }

    /// Name and security of the network this Mac is on. Nil without Wi-Fi or Location permission.
    static func currentNetwork() -> SavedNetwork? {
        guard let interface = CWWiFiClient.shared().interface(), let ssid = interface.ssid(), !ssid.isEmpty else { return nil }
        return SavedNetwork(ssid: ssid, security: WiFiSecurity(interface.security()))
    }

    /// Networks this Mac remembers, in the system's preferred order.
    static func savedNetworks() -> [SavedNetwork] {
        let profiles = CWWiFiClient.shared().interface()?.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        var seen = Set<String>()
        return profiles.compactMap { profile in
            guard let ssid = profile.ssid, !ssid.isEmpty, seen.insert(ssid).inserted else { return nil }
            return SavedNetwork(ssid: ssid, security: WiFiSecurity(profile.security))
        }
    }

    /// Crisp black-on-white QR code with a quiet zone, `side` pixels square.
    static func qrImage(payload: String, side: Int = 1024) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let modules = CIContext().createCGImage(output, from: output.extent),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let quietZone = CGFloat(side) * 0.06
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .none
        context.draw(modules, in: CGRect(x: quietZone, y: quietZone, width: CGFloat(side) - 2 * quietZone, height: CGFloat(side) - 2 * quietZone))
        return context.makeImage()
    }

    static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
