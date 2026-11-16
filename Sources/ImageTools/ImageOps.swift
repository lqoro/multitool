import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import KitCore

public enum CoverStyle: String, CaseIterable, Identifiable, Sendable {
    case blur, pixelate, blackBox

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .blur: "Blur"
        case .pixelate: "Pixelate"
        case .blackBox: "Black Box"
        }
    }
}

public enum ResizeMode: Equatable, Sendable {
    /// 100 keeps the size.
    case percentage(Double)
    case longestSide(Int)
    case exact(width: Int, height: Int, keepProportions: Bool)
}

/// One of the eight ways to turn/mirror an image: mirror left-right first (if `flipped`), then rotate
/// clockwise by `turns` quarter turns.
public struct Turn: Equatable, Sendable {
    public var turns: Int
    public var flipped: Bool

    public init(turns: Int = 0, flipped: Bool = false) {
        self.turns = ((turns % 4) + 4) % 4
        self.flipped = flipped
    }

    public static let identity = Turn()
    public var isIdentity: Bool { self == .identity }

    public func rotatedRight() -> Turn { Turn(turns: turns + 1, flipped: flipped) }
    public func rotatedLeft() -> Turn { Turn(turns: turns + 3, flipped: flipped) }
    /// Mirror left-right applied after the current change.
    public func flippedHorizontally() -> Turn { Turn(turns: 4 - turns, flipped: !flipped) }
    /// Mirror top-bottom applied after the current change.
    public func flippedVertically() -> Turn { Turn(turns: 6 - turns, flipped: !flipped) }

    /// The change that makes pixels stored with this EXIF orientation (1...8) upright.
    public init(exifOrientation: Int) {
        switch exifOrientation {
        case 2: self.init(turns: 0, flipped: true)
        case 3: self.init(turns: 2, flipped: false)
        case 4: self.init(turns: 2, flipped: true)
        case 5: self.init(turns: 3, flipped: true)
        case 6: self.init(turns: 1, flipped: false)
        case 7: self.init(turns: 1, flipped: true)
        case 8: self.init(turns: 3, flipped: false)
        default: self.init()
        }
    }

    public var summary: String {
        var parts: [String] = []
        switch turns {
        case 1: parts.append("rotated 90° right")
        case 2: parts.append("rotated 180°")
        case 3: parts.append("rotated 90° left")
        default: break
        }
        if flipped { parts.append(parts.isEmpty ? "mirrored left to right" : "after mirroring left to right") }
        guard let first = parts.first else { return "No change" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " ")
    }
}

/// Pure pixel operations: CGImage in, CGImage out.
public enum ImageOps {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func hasAlpha(_ image: CGImage) -> Bool {
        ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    /// 8-bit RGB(A) canvas in the image's own colour space when that is an RGB space, else sRGB.
    static func makeContext(width: Int, height: Int, like image: CGImage? = nil, alpha: Bool) throws -> CGContext {
        var space = sRGB
        if let own = image?.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue
        ) else { throw ToolError("Could not create a \(width) x \(height) image.") }
        return context
    }

    static func finish(_ context: CGContext) throws -> CGImage {
        guard let image = context.makeImage() else { throw ToolError("Could not render the image.") }
        return image
    }

    // MARK: Geometry

    public static func turned(_ image: CGImage, by turn: Turn) throws -> CGImage {
        guard !turn.isIdentity else { return image }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let swaps = turn.turns % 2 == 1
        let context = try makeContext(width: swaps ? image.height : image.width, height: swaps ? image.width : image.height, like: image, alpha: hasAlpha(image))
        context.interpolationQuality = .none
        context.translateBy(x: CGFloat(context.width) / 2, y: CGFloat(context.height) / 2)
        context.rotate(by: -CGFloat(turn.turns) * .pi / 2)
        context.scaleBy(x: turn.flipped ? -1 : 1, y: 1)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        return try finish(context)
    }

    public static func applyingOrientation(_ exifOrientation: Int, to image: CGImage) throws -> CGImage {
        try turned(image, by: Turn(exifOrientation: exifOrientation))
    }

    /// Pixel size a `width` x `height` image gets under `mode`. Without `enlarge`, longest-side and
    /// exact-size targets never make an image bigger; a percentage is always applied as given.
    public static func targetSize(width: Int, height: Int, mode: ResizeMode, enlarge: Bool) -> (width: Int, height: Int) {
        func scaled(_ factor: Double) -> (width: Int, height: Int) {
            (max(1, Int((Double(width) * factor).rounded())), max(1, Int((Double(height) * factor).rounded())))
        }
        switch mode {
        case .percentage(let percent):
            return scaled(max(percent, 0.1) / 100)
        case .longestSide(let side):
            let factor = Double(max(side, 1)) / Double(max(width, height))
            return factor > 1 && !enlarge ? (width, height) : scaled(factor)
        case .exact(let targetWidth, let targetHeight, let keepProportions):
            let boxWidth = max(targetWidth, 1), boxHeight = max(targetHeight, 1)
            if keepProportions {
                let factor = min(Double(boxWidth) / Double(width), Double(boxHeight) / Double(height))
                return factor > 1 && !enlarge ? (width, height) : scaled(factor)
            }
            return boxWidth >= width && boxHeight >= height && !enlarge ? (width, height) : (boxWidth, boxHeight)
        }
    }

    public static func resized(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard width != image.width || height != image.height else { return image }
        let context = try makeContext(width: width, height: height, like: image, alpha: hasAlpha(image))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try finish(context)
    }

    /// Composites the image over a solid colour. The result is opaque when the colour is.
    public static func flatten(_ image: CGImage, onto background: RGBA) throws -> CGImage {
        let context = try makeContext(width: image.width, height: image.height, like: image, alpha: background.a < 1)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(background.cgColor)
        context.fill(bounds)
        context.draw(image, in: bounds)
        return try finish(context)
    }

    // MARK: Hiding regions

    /// The whole image blurred or pixelated by `amount` pixels (blur radius / block size).
    static func filtered(_ image: CGImage, style: CoverStyle, amount: CGFloat) -> CIImage {
        let input = CIImage(cgImage: image).clampedToExtent()
        switch style {
        case .blur:
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = input
            filter.radius = Float(amount)
            return filter.outputImage ?? input
        case .pixelate:
            let filter = CIFilter.pixellate()
            filter.inputImage = input
            filter.scale = Float(amount)
            filter.center = .zero
            return filter.outputImage ?? input
        case .blackBox:
            return CIImage(color: .black)
        }
    }

    /// The whole image filtered, as a bitmap the same size as `image`.
    public static func filteredImage(_ image: CGImage, style: CoverStyle, amount: CGFloat) throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let result = ciContext.createCGImage(filtered(image, style: style, amount: amount), from: bounds, format: .RGBA8, colorSpace: image.colorSpace ?? sRGB) else {
            throw ToolError("Could not render the image.")
        }
        return result
    }

    /// Blur radius / mosaic block size for a region, from a 0...1 strength. Scales with the region so
    /// a preview at reduced size looks like the full-size result.
    public static func coverAmount(for region: CGRect, style: CoverStyle, strength: Double) -> CGFloat {
        let side = min(region.width, region.height)
        // Hiding must be real: even at the lowest strength, short text (a region only a few lines tall)
        // has to end up in one or two blocks, so the floor is half the region's short side (and at least 12 px).
        let fraction = style == .blur ? 0.3 + 0.3 * strength : 0.5 + 0.25 * strength
        return max(12, side * CGFloat(fraction))
    }

    /// Replaces the pixels inside `regions` (pixel rectangles, origin top-left). `strength` is 0...1.
    public static func covering(_ image: CGImage, regions: [CGRect], style: CoverStyle, strength: Double) throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let visible = regions.map { $0.integral.intersection(bounds) }.filter { !$0.isEmpty }
        guard !visible.isEmpty else { return image }
        let context = try makeContext(width: image.width, height: image.height, like: image, alpha: hasAlpha(image))
        context.draw(image, in: bounds)
        for region in visible {
            // Core Graphics and Core Image count rows from the bottom.
            let target = CGRect(x: region.minX, y: bounds.height - region.maxY, width: region.width, height: region.height)
            guard style != .blackBox else {
                context.setFillColor(RGBA.black.cgColor)
                context.fill(target)
                continue
            }
            let output = filtered(image, style: style, amount: coverAmount(for: region, style: style, strength: strength))
            guard let patch = ciContext.createCGImage(output, from: target, format: .RGBA8, colorSpace: context.colorSpace ?? sRGB) else {
                throw ToolError("Could not render the hidden area.")
            }
            context.setBlendMode(.copy)
            context.draw(patch, in: target)
            context.setBlendMode(.normal)
        }
        return try finish(context)
    }

    /// Converts rectangles in 0...1 units (origin top-left) to pixel rectangles.
    public static func pixelRects(_ unitRects: [CGRect], width: Int, height: Int) -> [CGRect] {
        unitRects.map {
            CGRect(x: $0.minX * CGFloat(width), y: $0.minY * CGFloat(height), width: $0.width * CGFloat(width), height: $0.height * CGFloat(height))
        }
    }
}
