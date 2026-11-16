import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ImageTools

private let red = RGBA(r: 1, g: 0, b: 0)

@Test(arguments: 1...8) func uprightMatchesImageIO(orientation: Int) throws {
    let dir = try TestImages.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("o\(orientation).jpg")
    TestImages.writeJPEG(TestImages.make(width: 40, height: 20, color: .white, marker: red), to: url, orientation: orientation)

    let ours = try ImageCodec.load(url).image
    let apple = try ImageCodec.loadThumbnail(url, maxPixel: 40)
    #expect(ours.width == apple.width && ours.height == apple.height)
    #expect(ImageCodec.uprightSize(of: url).map { [$0.width, $0.height] } == [ours.width, ours.height])
    // Sample the centre of each quadrant: red marker must land in the same place.
    for (fx, fy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
        let x = Int(Double(ours.width) * fx), y = Int(Double(ours.height) * fy)
        #expect((TestImages.pixel(ours, x: x, y: y).g < 100) == (TestImages.pixel(apple, x: x, y: y).g < 100))
    }
}

@Test func turnComposition() {
    #expect(Turn.identity.rotatedRight().rotatedRight().rotatedRight().rotatedRight().isIdentity)
    #expect(Turn.identity.flippedHorizontally().flippedHorizontally().isIdentity)
    #expect(Turn.identity.flippedVertically() == Turn(turns: 2, flipped: true))
    #expect(Turn(turns: 1).summary == "Rotated 90° right")
    #expect(Turn.identity.summary == "No change")
}

@Test func rotatingMovesMarker() throws {
    let image = TestImages.make(width: 40, height: 20, color: .white, marker: red)
    let right = try ImageOps.turned(image, by: Turn(turns: 1))
    #expect(right.width == 20 && right.height == 40)
    // Top-left marker moves to the top-right after a clockwise quarter turn.
    #expect(TestImages.pixel(right, x: 15, y: 5).g < 50)
    #expect(TestImages.pixel(right, x: 5, y: 5).g > 200)
    let mirrored = try ImageOps.turned(image, by: Turn(flipped: true))
    #expect(TestImages.pixel(mirrored, x: 35, y: 5).g < 50)
}

private func sized(width: Int, height: Int, mode: ResizeMode, enlarge: Bool) -> [Int] {
    let size = ImageOps.targetSize(width: width, height: height, mode: mode, enlarge: enlarge)
    return [size.width, size.height]
}

@Test func targetSizes() {
    #expect(sized(width: 4000, height: 3000, mode: .percentage(50), enlarge: false) == [2000, 1500])
    #expect(sized(width: 3000, height: 4000, mode: .longestSide(1920), enlarge: false) == [1440, 1920])
    #expect(sized(width: 800, height: 600, mode: .longestSide(1920), enlarge: false) == [800, 600])
    #expect(sized(width: 800, height: 600, mode: .longestSide(1600), enlarge: true) == [1600, 1200])
    #expect(sized(width: 4000, height: 3000, mode: .exact(width: 1080, height: 1080, keepProportions: true), enlarge: false) == [1080, 810])
    #expect(sized(width: 4000, height: 3000, mode: .exact(width: 1080, height: 1080, keepProportions: false), enlarge: false) == [1080, 1080])
    #expect(sized(width: 500, height: 500, mode: .exact(width: 1080, height: 1080, keepProportions: false), enlarge: false) == [500, 500])
}

@Test func resizeProducesTargetPixels() throws {
    let result = try ImageOps.resized(TestImages.make(width: 100, height: 50), width: 30, height: 15)
    #expect(result.width == 30 && result.height == 15)
}

@Test(arguments: CoverStyle.allCases) func coveringChangesOnlyTheRegion(style: CoverStyle) throws {
    // Left half red, right half white: blurring across the edge must change pixels inside only.
    // 85 wide so the red/white edge (x = 42) is not on the mosaic grid.
    let image = TestImages.make(width: 85, height: 80, color: .white, marker: red)
    let region = CGRect(x: 20, y: 0, width: 40, height: 40)
    let result = try ImageOps.covering(image, regions: [region], style: style, strength: 1)
    #expect(result.width == 85 && result.height == 80)
    let outside = TestImages.pixel(result, x: 70, y: 70)
    #expect(outside.r == 255 && outside.g == 255)
    let inside = TestImages.pixel(result, x: 40, y: 20)
    if style == .blackBox {
        #expect(inside.r == 0 && inside.g == 0 && inside.b == 0)
    } else {
        // Some pixels inside the region must have changed colour.
        let changed = (20..<60).flatMap { x in (0..<40).map { y in (x, y) } }
            .contains { TestImages.pixel(result, x: $0.0, y: $0.1).g != TestImages.pixel(image, x: $0.0, y: $0.1).g }
        #expect(changed)
    }
}

@Test func flattenPutsTransparencyOnColour() throws {
    let clear = TestImages.make(width: 4, height: 4, color: RGBA(r: 0, g: 0, b: 0, a: 0), alpha: true)
    let flat = try ImageOps.flatten(clear, onto: red)
    let p = TestImages.pixel(flat, x: 1, y: 1)
    #expect(p.r == 255 && p.g == 0 && p.a == 255)
}

@Test func visionUnitRectsAreFlippedAndClamped() {
    let rect = VisionOps.topLeftUnitRect(CGRect(x: 0.1, y: 0.7, width: 0.2, height: 0.2))
    #expect(abs(rect.minY - 0.1) < 1e-9)
    let padded = VisionOps.topLeftUnitRect(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), paddedBy: 0.2)
    #expect(padded.minX == 0 && padded.maxY == 1)
}

@Test func contactDetection() {
    #expect(VisionOps.containsContactDetail("Mail me at someone@example.com"))
    #expect(VisionOps.containsContactDetail("Call +1 415 555 0100"))
    #expect(VisionOps.containsContactDetail("see example.com/path"))
    #expect(!VisionOps.containsContactDetail("Quarterly results"))
}

@Test func blankImageHasNoFaces() throws {
    let result = try FaceBlur.apply(TestImages.make(width: 200, height: 200, color: .white), style: .blur, strength: 0.5)
    #expect(result.faces == 0)
}

@Test func findsTextLines() throws {
    let context = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: TestImages.sRGB,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(RGBA.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
    let previous = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSAttributedString(string: "hello@example.com", attributes: [.font: NSFont.systemFont(ofSize: 44)]).draw(at: CGPoint(x: 20, y: 35))
    NSGraphicsContext.current = previous
    let rects = try Redaction.find(.contacts, in: context.makeImage()!)
    #expect(rects.count == 1)
    #expect(try Redaction.find(.faces, in: context.makeImage()!).isEmpty)
}

@Test func coverAmountHasReadabilityFloor() {
    let strip = CGRect(x: 0, y: 0, width: 300, height: 20)
    for style in [CoverStyle.blur, .pixelate] {
        #expect(ImageOps.coverAmount(for: strip, style: style, strength: 0) >= 12)
    }
    #expect(ImageOps.coverAmount(for: strip, style: .pixelate, strength: 0) >= 10)
    let big = CGRect(x: 0, y: 0, width: 400, height: 400)
    #expect(ImageOps.coverAmount(for: big, style: .pixelate, strength: 0) >= 200)
}
