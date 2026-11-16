import CoreGraphics
import Foundation
import ImageIO
@testable import ImageTools

/// Small generated images for tests.
enum TestImages {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// `width` x `height`, filled with `color`, with an optional coloured top-left quadrant marker.
    static func make(width: Int, height: Int, color: RGBA = .white, marker: RGBA? = nil, alpha: Bool = false) -> CGImage {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: info.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let marker {
            context.setFillColor(marker.cgColor)
            // CG rows count from the bottom, so this is the top-left quadrant.
            context.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height - height / 2))
        }
        return context.makeImage()!
    }

    /// RGBA bytes of the pixel at (x, y), origin top-left.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    static func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ImageToolsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes `image` as JPEG with the given EXIF orientation and a GPS block.
    static func writeJPEG(_ image: CGImage, to url: URL, orientation: Int = 1, gps: Bool = false) {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if gps {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W",
            ]
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "TestCam", kCGImagePropertyTIFFModel: "One"]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
    }
}

func isClose(_ a: UInt8, _ b: UInt8, tolerance: Int = 6) -> Bool { abs(Int(a) - Int(b)) <= tolerance }
