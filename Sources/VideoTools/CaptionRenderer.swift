import AppKit
import ImageIO
import UniformTypeIdentifiers
import KitCore

struct CaptionStyle: Equatable {
    enum Size: String, CaseIterable, Identifiable {
        case small, medium, large
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        /// Font size as a fraction of the shorter side of the picture.
        var fraction: CGFloat {
            switch self {
            case .small: 0.04
            case .medium: 0.055
            case .large: 0.075
            }
        }
    }
    enum Position: String, CaseIterable, Identifiable {
        case bottom, top
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }
    enum Look: String, CaseIterable, Identifiable {
        case shadow, box
        var id: String { rawValue }
        var title: String { self == .shadow ? "White with shadow" : "White on black box" }
    }

    var size: Size = .medium
    var position: Position = .bottom
    var look: Look = .shadow
}

/// Draws captions as transparent, full-width strips that FFmpeg lays over the video.
enum CaptionRenderer {
    static func fontSize(width: Int, height: Int, style: CaptionStyle) -> CGFloat {
        max(CGFloat(min(width, height)) * style.size.fraction, 8)
    }

    static func margin(height: Int) -> Int { Int(CGFloat(height) * 0.04) }

    /// Vertical offset of a strip `stripHeight` tall on a picture `height` tall.
    static func overlayY(height: Int, stripHeight: Int, position: CaptionStyle.Position) -> Int {
        position == .top ? margin(height: height) : max(height - stripHeight - margin(height: height), 0)
    }

    private static func attributed(_ text: String, fontSize: CGFloat, style: CaptionStyle) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ]
        if style.look == .shadow {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
            shadow.shadowBlurRadius = fontSize * 0.12
            shadow.shadowOffset = NSSize(width: 0, height: -fontSize * 0.06)
            attributes[.shadow] = shadow
            attributes[.strokeColor] = NSColor.black
            attributes[.strokeWidth] = -2.5
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func textSize(_ string: NSAttributedString, width: Int) -> CGSize {
        let bounds = string.boundingRect(with: CGSize(width: CGFloat(width) * 0.9, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }

    /// Height of the strip needed to hold the tallest of `texts`.
    static func stripHeight(for texts: [String], width: Int, height: Int, style: CaptionStyle) -> Int {
        let size = fontSize(width: width, height: height, style: style)
        let tallest = texts.map { textSize(attributed($0, fontSize: size, style: style), width: width).height }.max() ?? size
        return min(VideoKit.even(Int(tallest + size * 0.8) + 1), VideoKit.even(height))
    }

    /// A `width` x `stripHeight` transparent image with `text` centred; nil text gives an empty strip.
    static func strip(text: String?, width: Int, height: Int, stripHeight: Int, style: CaptionStyle) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: width, height: stripHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ToolError("Could not draw captions at \(width)x\(stripHeight).") }
        if let text {
            let size = fontSize(width: width, height: height, style: style)
            let string = attributed(text, fontSize: size, style: style)
            let measured = textSize(string, width: width)
            let pad = size * 0.4
            // Hug the picture edge the captions sit on.
            let originY = style.position == .top ? CGFloat(stripHeight) - measured.height - pad : pad
            let textRect = CGRect(x: (CGFloat(width) - measured.width) / 2, y: originY, width: measured.width, height: measured.height)
            if style.look == .box {
                let box = textRect.insetBy(dx: -size * 0.45, dy: -size * 0.22)
                context.setFillColor(NSColor.black.withAlphaComponent(0.78).cgColor)
                context.addPath(CGPath(roundedRect: box, cornerWidth: size * 0.2, cornerHeight: size * 0.2, transform: nil))
                context.fillPath()
            }
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            string.draw(with: textRect, options: [.usesLineFragmentOrigin])
            NSGraphicsContext.current = previous
        }
        guard let image = context.makeImage() else { throw ToolError("Could not draw captions.") }
        return image
    }

    static func write(_ image: CGImage, to url: URL, type: UTType = .png) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("Could not create \(url.lastPathComponent).")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not write \(url.lastPathComponent).") }
    }

    /// Writes one strip per cue plus a blank one and the ffconcat list into `folder`.
    /// Returns the list URL and the strip height.
    static func writeTrack(cues: [SubtitleCue], width: Int, height: Int, style: CaptionStyle, into folder: URL) throws -> (list: URL, stripHeight: Int) {
        let stripHeight = stripHeight(for: cues.map(\.text), width: width, height: height, style: style)
        try write(strip(text: nil, width: width, height: height, stripHeight: stripHeight, style: style), to: folder.appendingPathComponent("blank.png"))
        for (index, cue) in cues.enumerated() {
            try Task.checkCancellation()
            let image = try strip(text: cue.text, width: width, height: height, stripHeight: stripHeight, style: style)
            try write(image, to: folder.appendingPathComponent("cue\(index).png"))
        }
        let list = folder.appendingPathComponent("captions.txt")
        try SubtitleTimeline(cues: cues).concatList(blankName: "blank.png") { "cue\($0).png" }
            .write(to: list, atomically: true, encoding: .utf8)
        return (list, stripHeight)
    }
}
