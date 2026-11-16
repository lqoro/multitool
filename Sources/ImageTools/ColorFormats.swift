import AppKit
import SwiftUI

/// An sRGB colour with components in 0...1. The plain value type every image tool passes around.
public struct RGBA: Equatable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public static let white = RGBA(r: 1, g: 1, b: 1)
    public static let black = RGBA(r: 0, g: 0, b: 0)

    /// Parses "#RGB", "#RGBA", "#RRGGBB" or "#RRGGBBAA" (the "#" is optional).
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard [3, 4, 6, 8].contains(text.count), text.allSatisfy(\.isHexDigit) else { return nil }
        if text.count <= 4 { text = text.map { "\($0)\($0)" }.joined() }
        guard let value = UInt64(text, radix: 16) else { return nil }
        let hasAlpha = text.count == 8
        let rgb = hasAlpha ? value >> 8 : value
        self.init(
            r: Double((rgb >> 16) & 0xFF) / 255,
            g: Double((rgb >> 8) & 0xFF) / 255,
            b: Double(rgb & 0xFF) / 255,
            a: hasAlpha ? Double(value & 0xFF) / 255 : 1
        )
    }

    public init(_ color: NSColor) {
        let srgb = color.usingColorSpace(.sRGB) ?? .black
        self.init(r: srgb.redComponent, g: srgb.greenComponent, b: srgb.blueComponent, a: srgb.alphaComponent)
    }

    public init(_ color: Color) { self.init(NSColor(color)) }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
    }

    public var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    var bytes: (r: Int, g: Int, b: Int, a: Int) {
        (Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()), Int((a * 255).rounded()))
    }

    // MARK: Formats

    public func hex(includeAlpha: Bool = false) -> String {
        let c = bytes
        let base = String(format: "#%02X%02X%02X", c.r, c.g, c.b)
        return includeAlpha ? base + String(format: "%02X", c.a) : base
    }

    public func cssRGB(includeAlpha: Bool = false) -> String {
        let c = bytes
        return includeAlpha ? "rgba(\(c.r), \(c.g), \(c.b), \(Self.trim(a, 2)))" : "rgb(\(c.r), \(c.g), \(c.b))"
    }

    /// Hue in degrees (0..<360), saturation and lightness in 0...1.
    public var hsl: (h: Double, s: Double, l: Double) {
        let maxC = max(r, g, b), minC = min(r, g, b)
        let l = (maxC + minC) / 2
        let delta = maxC - minC
        guard delta > 1e-9 else { return (0, 0, l) }
        let s = delta / (1 - abs(2 * l - 1))
        var h: Double
        if maxC == r {
            h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxC == g {
            h = (b - r) / delta + 2
        } else {
            h = (r - g) / delta + 4
        }
        h *= 60
        if h < 0 { h += 360 }
        return (h, s, l)
    }

    public func cssHSL(includeAlpha: Bool = false) -> String {
        let v = hsl
        let body = "\(Int(v.h.rounded()) % 360), \(Int((v.s * 100).rounded()))%, \(Int((v.l * 100).rounded()))%"
        return includeAlpha ? "hsla(\(body), \(Self.trim(a, 2)))" : "hsl(\(body))"
    }

    /// OKLab: lightness 0...1 and the a/b opponent axes.
    public var oklab: (l: Double, a: Double, b: Double) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let lr = linear(r), lg = linear(g), lb = linear(b)
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    /// OKLCH: lightness 0...1, chroma, hue in degrees.
    public var oklch: (l: Double, c: Double, h: Double) {
        let lab = oklab
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        var hue = atan2(lab.b, lab.a) * 180 / .pi
        if hue < 0 { hue += 360 }
        return (lab.l, chroma, chroma < 1e-4 ? 0 : hue)
    }

    public func cssOKLCH(includeAlpha: Bool = false) -> String {
        let v = oklch
        let body = "\(Self.trim(v.l * 100, 1))% \(Self.trim(v.c, 3)) \(Self.trim(v.h, 1))"
        return includeAlpha ? "oklch(\(body) / \(Self.trim(a, 2)))" : "oklch(\(body))"
    }

    public func swiftUICode(includeAlpha: Bool = false) -> String {
        let body = "red: \(Self.trim(r, 3)), green: \(Self.trim(g, 3)), blue: \(Self.trim(b, 3))"
        return includeAlpha ? "Color(\(body), opacity: \(Self.trim(a, 2)))" : "Color(\(body))"
    }

    public func nsColorCode(includeAlpha: Bool = false) -> String {
        "NSColor(srgbRed: \(Self.trim(r, 3)), green: \(Self.trim(g, 3)), blue: \(Self.trim(b, 3)), alpha: \(includeAlpha ? Self.trim(a, 2) : "1"))"
    }

    public func uiColorCode(includeAlpha: Bool = false) -> String {
        "UIColor(red: \(Self.trim(r, 3)), green: \(Self.trim(g, 3)), blue: \(Self.trim(b, 3)), alpha: \(includeAlpha ? Self.trim(a, 2) : "1"))"
    }

    /// Every copyable format, in display order.
    public func formats(includeAlpha: Bool) -> [(name: String, value: String)] {
        [
            ("HEX", hex(includeAlpha: includeAlpha)),
            ("RGB", cssRGB(includeAlpha: includeAlpha)),
            ("HSL", cssHSL(includeAlpha: includeAlpha)),
            ("OKLCH", cssOKLCH(includeAlpha: includeAlpha)),
            ("SwiftUI", swiftUICode(includeAlpha: includeAlpha)),
            ("NSColor", nsColorCode(includeAlpha: includeAlpha)),
            ("UIColor", uiColorCode(includeAlpha: includeAlpha)),
        ]
    }

    /// Fixed decimals with trailing zeros removed: 0.500 -> "0.5", 1.000 -> "1".
    static func trim(_ value: Double, _ decimals: Int) -> String {
        var text = String(format: "%.\(decimals)f", value)
        guard text.contains(".") else { return text }
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    // MARK: Contrast (WCAG 2)

    public var relativeLuminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    public func contrastRatio(with other: RGBA) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

public enum ContrastGrade {
    /// Pass/fail for each WCAG 2 level at a given contrast ratio.
    public static func results(for ratio: Double) -> [(label: String, passes: Bool)] {
        [
            ("AA normal text", ratio >= 4.5),
            ("AA large text", ratio >= 3),
            ("AAA normal text", ratio >= 7),
            ("AAA large text", ratio >= 4.5),
        ]
    }
}

public enum ColorHistory {
    public static let limit = 20

    /// Newest first, no duplicates, capped at `limit`.
    public static func adding(_ hex: String, to history: [String]) -> [String] {
        Array(([hex] + history.filter { $0 != hex }).prefix(limit))
    }
}

public enum Palette {
    /// The main colours of an image, most common first. Similar colours are merged.
    public static func dominant(in image: CGImage, count: Int) -> [RGBA] {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        struct Bucket { var r = 0.0, g = 0.0, b = 0.0, n = 0.0 }
        var buckets: [Int: Bucket] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 127 {
            let alpha = Double(pixels[index + 3])
            let r = Double(pixels[index]) / alpha, g = Double(pixels[index + 1]) / alpha, b = Double(pixels[index + 2]) / alpha
            let key = (Int(min(r, 1) * 15.99) << 8) | (Int(min(g, 1) * 15.99) << 4) | Int(min(b, 1) * 15.99)
            var bucket = buckets[key] ?? Bucket()
            bucket.r += r; bucket.g += g; bucket.b += b; bucket.n += 1
            buckets[key] = bucket
        }
        var result: [RGBA] = []
        for bucket in buckets.values.sorted(by: { $0.n > $1.n }) {
            let candidate = RGBA(r: bucket.r / bucket.n, g: bucket.g / bucket.n, b: bucket.b / bucket.n)
            let isDistinct = result.allSatisfy {
                let dr = $0.r - candidate.r, dg = $0.g - candidate.g, db = $0.b - candidate.b
                return (dr * dr + dg * dg + db * db).squareRoot() > 0.16
            }
            if isDistinct { result.append(candidate) }
            if result.count == count { break }
        }
        return result
    }
}
