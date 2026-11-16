import CoreGraphics
import Foundation
import ImageIO
import KitCore
import Testing
@testable import ImageTools

@Test(arguments: [ImageFormat.jpeg, .png, .heic, .tiff]) func encodesAndDecodes(format: ImageFormat) throws {
    let data = try ImageCodec.encode(TestImages.make(width: 32, height: 24, color: .white, marker: .black), as: format)
    let source = CGImageSourceCreateWithData(data as CFData, nil)!
    #expect(ImageFormat(utType: CGImageSourceGetType(source)! as String) == format)
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    #expect(image.width == 32 && image.height == 24)
}

@Test func jpegFlattensTransparencyOnWhite() throws {
    let clear = TestImages.make(width: 8, height: 8, color: RGBA(r: 0, g: 0, b: 0, a: 0), alpha: true)
    let data = try ImageCodec.encode(clear, as: .jpeg)
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
    #expect(TestImages.pixel(image, x: 4, y: 4).r > 245)
}

@Test func keepingFormat() {
    #expect(ImageFormat.keeping(.webp) == .png)
    #expect(ImageFormat.keeping(nil) == .png)
    #expect(ImageFormat.keeping(.heic) == .heic)
}

@Test func webpArguments() {
    let cwebp = WebPEncoder.arguments(backend: .cwebp("/x/cwebp"), input: "in.png", output: "out.webp", quality: 0.8, keepMetadata: false)
    #expect(cwebp == ["-quiet", "-q", "80", "-metadata", "none", "in.png", "-o", "out.webp"])
    let ffmpeg = WebPEncoder.arguments(backend: .ffmpeg("/x/ffmpeg"), input: "in.png", output: "out.webp", quality: 0.5, keepMetadata: true)
    #expect(ffmpeg == ["-i", "in.png", "-c:v", "libwebp", "-quality", "50", "out.webp"])
}

/// Real WebP encode with whichever backend this Mac has; skipped when neither is installed.
@Test func writesWebPWhenEncoderPresent() async throws {
    guard await WebPEncoder.backend() != nil else { return }
    let dir = try TestImages.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("out.webp")
    try await ImageCodec.write(TestImages.make(width: 40, height: 30, color: .white, marker: .black), to: url, as: .webp, quality: 0.8)
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    #expect((CGImageSourceGetType(source)! as String) == "org.webmproject.webp")
    #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 40)
}

@Test func stripsMetadataButKeepsOrientation() throws {
    let dir = try TestImages.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("photo.jpg")
    TestImages.writeJPEG(TestImages.make(width: 40, height: 20), to: url, orientation: 6, gps: true)

    let found = MetadataStripper.findings(in: MetadataStripper.properties(of: url)!)
    #expect(found.contains { $0.label == "Location" && $0.value.contains("51.5000") })
    #expect(found.contains { $0.label == "Camera" && $0.value == "TestCam One" })

    let clean = try MetadataStripper.strip(url, keepOrientation: true)
    let properties = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(clean.data as CFData, nil)!, 0, nil) as! [CFString: Any]
    #expect(properties[kCGImagePropertyGPSDictionary] == nil)
    #expect(((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake]) == nil)
    #expect((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue == 6)

    let bare = try MetadataStripper.strip(url, keepOrientation: false)
    let bareProps = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(bare.data as CFData, nil)!, 0, nil) as! [CFString: Any]
    #expect((bareProps[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1 == 1)
}

@Test func compressedCopyIsNeverBigger() throws {
    let dir = try TestImages.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("photo.jpg")
    TestImages.writeJPEG(TestImages.make(width: 300, height: 200, color: .white, marker: .black), to: url)
    for level in CompressLevel.allCases {
        let out = try Compression.compress(url, into: dir, level: level, target: .keep, keepMetadata: true)
        #expect(Files.size(out) <= Files.size(url))
        #expect(out != url)
    }
    let heic = try Compression.compress(url, into: dir, level: .medium, target: .heic, keepMetadata: false)
    #expect(heic.pathExtension == "heic")
}

@Test func beautifyCanvasSizes() {
    #expect(sizeOf(Beautify.canvasSize(width: 1000, height: 500, padding: 50, aspect: .auto)) == [1100, 600])
    #expect(sizeOf(Beautify.canvasSize(width: 1000, height: 500, padding: 50, aspect: .square)) == [1100, 1100])
    #expect(sizeOf(Beautify.canvasSize(width: 1000, height: 500, padding: 50, aspect: .wide)) == [1100, 619])
    #expect(sizeOf(Beautify.canvasSize(width: 500, height: 1000, padding: 0, aspect: .wide)) == [1778, 1000])
    #expect(sizeOf(Beautify.canvasSize(width: 1000, height: 1000, padding: 0, aspect: .story)) == [1000, 1778])
}

private func sizeOf(_ size: (width: Int, height: Int)) -> [Int] { [size.width, size.height] }

@Test func beautifyKeepsResolutionAndRoundsCorners() throws {
    let shot = TestImages.make(width: 400, height: 200, color: RGBA(r: 0, g: 0, b: 1))
    var style = FrameStyle(padding: 0.1, cornerRadius: 0.05, shadow: 0)
    style.background = .transparent
    let framed = try Beautify.render(shot, style: style)
    #expect(framed.width == 480 && framed.height == 280)
    #expect(TestImages.pixel(framed, x: 5, y: 5).a == 0) // padding is see-through
    #expect(TestImages.pixel(framed, x: 41, y: 41).a == 0) // rounded corner cut away
    #expect(TestImages.pixel(framed, x: 240, y: 140).b == 255) // screenshot untouched in the middle
    style.background = .solid(.white)
    #expect(TestImages.pixel(try Beautify.render(shot, style: style), x: 5, y: 5).r == 255)
}

@Test func removeBackgroundReportsMissingSubject() {
    // A flat image has no subject; the tool must fail that file clearly, not crash.
    #expect(throws: (any Error).self) {
        _ = try BackgroundRemoval.apply(TestImages.make(width: 256, height: 256, color: .white), background: nil, cropToSubject: false)
    }
}
