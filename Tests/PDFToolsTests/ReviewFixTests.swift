import Testing
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import PDFTools

struct ReviewFixTests {
    @Test func restrictedPdfGetsSeparateOwnerPassword() {
        let restricted = PDFOps.protectOptions(password: "p", allowPrinting: false, allowCopying: true)
        #expect(restricted[.userPasswordOption] as? String == "p")
        #expect((restricted[.ownerPasswordOption] as? String) != "p")
        let open = PDFOps.protectOptions(password: "p", allowPrinting: true, allowCopying: true)
        #expect(open[.ownerPasswordOption] as? String == "p")
    }

    @Test func downscaledImageKeepsPhysicalSize() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wide-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = CGContext(data: nil, width: 16000, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        let loaded = try PDFRender.loadImage(url)
        #expect(loaded.image.width == 8000)
        // 16000 px at 72 dpi is 16000 pt; the 8000 px copy must be 8000 px at 36 dpi.
        #expect(abs(loaded.dpi - 36) < 0.5)
    }
}
