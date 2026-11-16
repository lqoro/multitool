import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import KitCore

enum WiFiSecurity: String, CaseIterable, Identifiable {
    case wpa = "WPA", wep = "WEP", open = "nopass"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wpa: "WPA / WPA2 / WPA3"
        case .wep: "WEP"
        case .open: "None"
        }
    }
}

enum QRCorrection: String, CaseIterable, Identifiable {
    case low = "L", medium = "M", quartile = "Q", high = "H"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .low: "Low (7%)"
        case .medium: "Medium (15%)"
        case .quartile: "Quartile (25%)"
        case .high: "High (30%)"
        }
    }
}

struct WiFiNetwork: Equatable {
    var ssid: String
    var password: String
    var security: WiFiSecurity
    var hidden: Bool
}

struct QRColor: Equatable {
    var red: Double, green: Double, blue: Double

    static let black = QRColor(red: 0, green: 0, blue: 0)
    static let white = QRColor(red: 1, green: 1, blue: 1)

    var hex: String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    /// WCAG contrast ratio against `other` (1...21). Scanners need clear contrast.
    func contrast(with other: QRColor) -> Double {
        func channel(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        func luminance(_ c: QRColor) -> Double { 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue) }
        let a = luminance(self), b = luminance(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// Square grid of modules, row by row from the top. `true` is a dark module. No quiet zone.
struct QRMatrix: Equatable {
    let size: Int
    let modules: [Bool]

    func isDark(_ x: Int, _ y: Int) -> Bool { modules[y * size + x] }
}

struct DetectedCode: Identifiable, Equatable {
    let id = UUID()
    let kind: String
    let payload: String

    static func == (a: DetectedCode, b: DetectedCode) -> Bool { a.kind == b.kind && a.payload == b.payload }
}

enum QRCode {
    static let quietZone = 4

    // MARK: Payloads

    /// Escapes the characters that have meaning in a `WIFI:` payload.
    static func escapeWiFi(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\;,:\"".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    static func wifiPayload(_ network: WiFiNetwork) -> String {
        var payload = "WIFI:T:\(network.security.rawValue);S:\(escapeWiFi(network.ssid));"
        if network.security != .open { payload += "P:\(escapeWiFi(network.password));" }
        if network.hidden { payload += "H:true;" }
        return payload + ";"
    }

    /// Reads a `WIFI:` payload back into its parts. Nil when `payload` is not one.
    static func parseWiFi(_ payload: String) -> WiFiNetwork? {
        guard payload.uppercased().hasPrefix("WIFI:") else { return nil }
        var fields: [String: String] = [:]
        var key = "", value = "", inValue = false, escaped = false
        for character in payload.dropFirst(5) {
            if escaped {
                value.append(character)
                escaped = false
            } else if character == "\\" && inValue {
                escaped = true
            } else if character == ":" && !inValue {
                inValue = true
            } else if character == ";" {
                if !key.isEmpty { fields[key.uppercased()] = value }
                key = ""; value = ""; inValue = false
            } else if inValue {
                value.append(character)
            } else {
                key.append(character)
            }
        }
        guard let ssid = fields["S"], !ssid.isEmpty else { return nil }
        let type = (fields["T"] ?? "").uppercased()
        let security: WiFiSecurity = type == "WEP" ? .wep : (type.hasPrefix("WPA") || type == "SAE" ? .wpa : .open)
        return WiFiNetwork(ssid: ssid, password: fields["P"] ?? "", security: security, hidden: fields["H"]?.lowercased() == "true")
    }

    /// Adds `https://` when the text has no scheme, so phones treat it as a link.
    static func normalizedLink(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil { return trimmed }
        return "https://" + trimmed
    }

    /// A web address that is safe to hand to the browser, if `payload` is one.
    static func webURL(_ payload: String) -> URL? {
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    // MARK: Generating

    static func matrix(for text: String, correction: QRCorrection) throws -> QRMatrix {
        guard !text.isEmpty else { throw ToolError("Enter something to encode.") }
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw ToolError("QR generation is unavailable.") }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue(correction.rawValue, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage, output.extent.width >= 21, output.extent.width < 1000 else {
            throw ToolError("That is too much content for one QR code. Shorten it or lower the error correction.")
        }
        let width = Int(output.extent.width), height = Int(output.extent.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            output, toBitmap: &pixels, rowBytes: width * 4, bounds: output.extent,
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        let dark = (0..<(width * height)).map { pixels[$0 * 4] < 128 }
        return try trimmed(dark, width: width, height: height)
    }

    /// Cuts the blank border Core Image adds and makes sure the code is the right way up.
    static func trimmed(_ dark: [Bool], width: Int, height: Int) throws -> QRMatrix {
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width where dark[y * width + x] {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let size = maxX - minX + 1
        guard maxX >= 0, size == maxY - minY + 1, size >= 21 else { throw ToolError("Could not build the QR code.") }
        var rows = (0..<size).map { y in (0..<size).map { x in dark[(minY + y) * width + minX + x] } }
        // Three corners carry a finder pattern; the bottom-right one never does.
        func hasFinder(x: Int, y: Int) -> Bool {
            (0..<7).allSatisfy { dy in
                (0..<7).allSatisfy { dx in
                    let ring = dx == 0 || dx == 6 || dy == 0 || dy == 6
                    let core = (2...4).contains(dx) && (2...4).contains(dy)
                    return rows[y + dy][x + dx] == (ring || core)
                }
            }
        }
        if !hasFinder(x: size - 7, y: 0) && hasFinder(x: size - 7, y: size - 7) { rows.reverse() }
        return QRMatrix(size: size, modules: rows.flatMap { $0 })
    }

    static func svg(_ matrix: QRMatrix, side: Int, foreground: QRColor, background: QRColor) -> String {
        let total = matrix.size + quietZone * 2
        var path = ""
        for y in 0..<matrix.size {
            var x = 0
            while x < matrix.size {
                guard matrix.isDark(x, y) else { x += 1; continue }
                var run = 1
                while x + run < matrix.size, matrix.isDark(x + run, y) { run += 1 }
                path += "M\(x + quietZone) \(y + quietZone)h\(run)v1h-\(run)z"
                x += run
            }
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(side)" height="\(side)" viewBox="0 0 \(total) \(total)" shape-rendering="crispEdges">
        <rect width="\(total)" height="\(total)" fill="\(background.hex)"/>
        <path fill="\(foreground.hex)" d="\(path)"/>
        </svg>

        """
    }

    static func image(_ matrix: QRMatrix, side: Int, foreground: QRColor, background: QRColor) -> CGImage? {
        guard side > 0, let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let total = matrix.size + quietZone * 2
        let scale = Double(side) / Double(total)
        // Snap every module edge to a whole pixel so neighbours never leave a gap.
        func edge(_ module: Int) -> Int { Int((Double(module) * scale).rounded(.down)) }
        context.setShouldAntialias(false)
        context.setFillColor(background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(foreground.cgColor)
        for y in 0..<matrix.size {
            for x in 0..<matrix.size where matrix.isDark(x, y) {
                let left = edge(x + quietZone), right = edge(x + quietZone + 1)
                let top = edge(y + quietZone), bottom = edge(y + quietZone + 1)
                context.fill(CGRect(x: left, y: side - bottom, width: right - left, height: bottom - top))
            }
        }
        return context.makeImage()
    }

    static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ToolError("Could not create the PNG.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not create the PNG.") }
        return data as Data
    }

    // MARK: Reading

    static func loadImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ToolError("\(url.lastPathComponent) is not an image that can be read.")
        }
        return image
    }

    /// Every QR code and barcode Vision finds in `image`.
    static func detect(in image: CGImage) throws -> [DetectedCode] {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
            return DetectedCode(kind: symbologyName(observation.symbology.rawValue), payload: payload)
        }
    }

    /// "VNBarcodeSymbologyEAN13" becomes "EAN13".
    static func symbologyName(_ rawValue: String) -> String {
        rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
    }
}
