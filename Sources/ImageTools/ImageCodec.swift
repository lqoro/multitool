import CoreGraphics
import Foundation
import ImageIO
import KitCore
import UniformTypeIdentifiers

public enum ImageFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg, png, heic, tiff, webp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        case .tiff: "TIFF"
        case .webp: "WebP"
        }
    }

    public var ext: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .tiff: "tiff"
        case .webp: "webp"
        }
    }

    public var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .tiff: .tiff
        case .webp: .webP
        }
    }

    public var isLossy: Bool { self == .jpeg || self == .heic || self == .webp }
    public var supportsAlpha: Bool { self != .jpeg }

    public init?(utType identifier: String) {
        guard let type = UTType(identifier), let match = Self.allCases.first(where: { type.conforms(to: $0.utType) }) else { return nil }
        self = match
    }

    /// Format to use when a tool keeps the source format: the same one when macOS can write it, else PNG.
    public static func keeping(_ source: ImageFormat?) -> ImageFormat {
        guard let source, source != .webp else { return .png }
        return source
    }
}

public struct LoadedImage {
    public let image: CGImage
    /// ImageIO properties of the source file (EXIF, GPS, TIFF...).
    public let properties: [CFString: Any]
    public let format: ImageFormat?
}

public enum ImageCodec {
    /// Types the batch image tools accept.
    public static let inputTypes: [UTType] = [.image]

    /// Decodes the first image in `url`. With `upright`, the EXIF orientation is applied to the pixels.
    public static func load(_ url: URL, upright: Bool = true) throws -> LoadedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ToolError("\(url.lastPathComponent) is not an image this Mac can read.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let format = (CGImageSourceGetType(source) as String?).flatMap(ImageFormat.init(utType:))
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let image = upright ? try ImageOps.applyingOrientation(orientation, to: raw) : raw
        return LoadedImage(image: image, properties: properties, format: format)
    }

    /// Pixel size as displayed (EXIF orientation applied), read from the header without decoding.
    public static func uprightSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return Turn(exifOrientation: orientation).turns % 2 == 1 ? (height, width) : (width, height)
    }

    /// A small upright copy for previews; the longest side is at most `maxPixel`.
    public static func loadThumbnail(_ url: URL, maxPixel: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("\(url.lastPathComponent) is not an image this Mac can read.")
        }
        return image
    }

    /// The metadata worth carrying over to an edited copy whose pixels are already upright.
    public static func keptMetadata(_ properties: [CFString: Any]) -> [CFString: Any] {
        var kept: [CFString: Any] = [:]
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary,
                    kCGImagePropertyMakerAppleDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let value = properties[key] { kept[key] = value }
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            kept[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            kept[kCGImagePropertyTIFFDictionary] = tiff
        }
        return kept
    }

    /// Encodes with ImageIO. `quality` (0...1) applies to lossy formats. WebP is not supported here; use `write`.
    public static func encode(_ image: CGImage, as format: ImageFormat, quality: Double = 0.9, properties: [CFString: Any] = [:]) throws -> Data {
        guard format != .webp else { throw ToolError(WebPEncoder.missingMessage) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac cannot write \(format.title) images.")
        }
        var options = properties
        if format.isLossy { options[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1) }
        if format == .tiff {
            var tiff = options[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5 // LZW, lossless
            options[kCGImagePropertyTIFFDictionary] = tiff
        }
        // JPEG has no transparency; put see-through pixels on white rather than black.
        let source = !format.supportsAlpha && ImageOps.hasAlpha(image) ? try ImageOps.flatten(image, onto: .white) : image
        CGImageDestinationAddImage(destination, source, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Could not encode the image as \(format.title).") }
        return data as Data
    }

    /// Encodes and writes to `url`. WebP goes through cwebp or FFmpeg.
    public static func write(_ image: CGImage, to url: URL, as format: ImageFormat, quality: Double = 0.9, properties: [CFString: Any] = [:]) async throws {
        guard format == .webp else {
            try encode(image, as: format, quality: quality, properties: properties).write(to: url, options: .atomic)
            return
        }
        guard let backend = await WebPEncoder.backend() else { throw ToolError(WebPEncoder.missingMessage) }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("multitool-\(UUID().uuidString).png")
        try encode(image, as: .png, properties: properties).write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        let args = WebPEncoder.arguments(backend: backend, input: temp.path, output: url.path, quality: quality, keepMetadata: !properties.isEmpty)
        switch backend {
        case .cwebp(let path): try await Shell.runChecked(path, args)
        case .ffmpeg: try await FFmpeg.run(args)
        }
    }
}

/// WebP writing. ImageIO on macOS reads WebP but cannot write it, so this shells out.
public enum WebPEncoder {
    public enum Backend: Equatable, Sendable {
        case cwebp(String)
        case ffmpeg(String)
    }

    public static let missingMessage = "Saving WebP needs the cwebp tool. Install it with: brew install webp"

    /// cwebp when present, else an FFmpeg build that includes libwebp, else nil.
    public static func backend() async -> Backend? {
        if let cwebp = Shell.which("cwebp") { return .cwebp(cwebp) }
        guard let ffmpeg = FFmpeg.ffmpegPath,
              let encoders = try? await Shell.run(ffmpeg, ["-hide_banner", "-encoders"]),
              encoders.stdout.contains("libwebp") else { return nil }
        return .ffmpeg(ffmpeg)
    }

    public static func arguments(backend: Backend, input: String, output: String, quality: Double, keepMetadata: Bool) -> [String] {
        let percent = String(Int((min(max(quality, 0), 1) * 100).rounded()))
        switch backend {
        case .cwebp:
            return ["-quiet", "-q", percent, "-metadata", keepMetadata ? "all" : "none", input, "-o", output]
        case .ffmpeg:
            return ["-i", input, "-c:v", "libwebp", "-quality", percent] + (keepMetadata ? [] : ["-map_metadata", "-1"]) + [output]
        }
    }
}

/// Runs CPU-heavy image work away from the main thread. Cancelling the caller cancels the work, which
/// stops at its next `Task.checkCancellation()`.
func offMain<T>(_ work: @escaping () async throws -> T) async throws -> T {
    let task = Task.detached(priority: .userInitiated) { try await work() }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}
