import CoreGraphics
import CoreImage
import Foundation
import KitCore
import Vision

/// On-device detection with the Vision framework. Rectangles are in 0...1 units with the origin top-left.
public enum VisionOps {
    /// Vision reports rectangles from the bottom-left; flip to top-left and clamp to the image.
    public static func topLeftUnitRect(_ box: CGRect, paddedBy padding: CGFloat = 0) -> CGRect {
        let flipped = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        return flipped.insetBy(dx: -box.width * padding, dy: -box.height * padding)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Faces, each grown a little so hair and chin are covered too.
    public static func faces(in image: CGImage) throws -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).map { topLeftUnitRect($0.boundingBox, paddedBy: 0.15) }
    }

    /// Every line of text Vision can read, with where it is.
    public static func textLines(in image: CGImage) throws -> [(text: String, rect: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return (text, topLeftUnitRect(observation.boundingBox, paddedBy: 0.04))
        }
    }

    /// True when the text holds an email address, phone number or web link.
    public static func containsContactDetail(_ text: String) -> Bool {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return false }
        return detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The main subject(s) on a transparent background, optionally trimmed to the subject.
    public static func cutout(_ image: CGImage, cropToSubject: Bool) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw ToolError("No subject was found in this image.")
        }
        let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: cropToSubject)
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let result = ImageOps.ciContext.createCGImage(masked, from: masked.extent, format: .RGBA8, colorSpace: ImageOps.sRGB) else {
            throw ToolError("Could not render the cutout.")
        }
        return result
    }
}
