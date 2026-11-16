import SwiftUI
import KitCore

/// Registry for this module. Add one `Tool` per tool; keep each tool's view in its own file.
public enum ImageTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(id: "images.blurfaces", name: "Blur Faces", summary: "Find faces in photos and blur, pixelate or black them out.",
                 category: .images, symbol: "face.dashed", keywords: ["privacy", "anonymize", "pixelate", "censor", "people"]) { BlurFacesTool() },
            Tool(id: "images.beautify", name: "Beautify Screenshot", summary: "Frame screenshots on a background with padding, rounded corners and a shadow.",
                 category: .images, symbol: "sparkles.rectangle.stack", keywords: ["frame", "background", "gradient", "shadow", "social", "mockup"]) { BeautifyTool() },
            Tool(id: "images.removebg", name: "Remove Background", summary: "Cut the subject out of photos onto a transparent or solid background.",
                 category: .images, symbol: "person.crop.rectangle", keywords: ["cutout", "transparent", "png", "subject", "lift"]) { RemoveBackgroundTool() },
            Tool(id: "images.convert", name: "Convert Images", summary: "Save photos as JPEG, PNG, HEIC, TIFF or WebP.",
                 category: .images, symbol: "arrow.triangle.2.circlepath", keywords: ["heic to jpg", "format", "webp", "png", "tiff"]) { ConvertTool() },
            Tool(id: "images.compress", name: "Compress Images", summary: "Make photos smaller without a visible drop in quality.",
                 category: .images, symbol: "arrow.down.right.and.arrow.up.left", keywords: ["shrink", "reduce", "file size", "optimize", "jpeg"]) { CompressTool() },
            Tool(id: "images.resize", name: "Resize Images", summary: "Scale photos by percentage, longest side or exact size.",
                 category: .images, symbol: "arrow.up.left.and.arrow.down.right", keywords: ["scale", "dimensions", "pixels", "width", "height", "bulk"]) { ResizeTool() },
            Tool(id: "images.rotate", name: "Rotate Images", summary: "Turn or mirror many photos at once.",
                 category: .images, symbol: "rotate.right", keywords: ["flip", "mirror", "turn", "orientation"]) { RotateTool() },
            Tool(id: "images.metadata", name: "Remove Metadata", summary: "Strip location, camera and date details from photos.",
                 category: .images, symbol: "location.slash", keywords: ["exif", "gps", "privacy", "iptc", "xmp", "strip"]) { MetadataTool() },
            Tool(id: "images.colorpicker", name: "Color Picker", summary: "Pick any colour on screen and copy it as HEX, RGB, HSL or code.",
                 category: .images, symbol: "eyedropper", keywords: ["colour", "hex", "rgb", "hsl", "oklch", "tailwind", "palette", "contrast", "wcag"]) { ColorPickerTool() },
            Tool(id: "images.redact", name: "Redact Image", summary: "Blur, pixelate or black out any part of a photo or screenshot.",
                 category: .images, symbol: "eye.slash", keywords: ["blur", "hide", "censor", "black out", "pixelate", "privacy"]) { RedactTool() },
            Tool(id: "images.annotate", name: "Annotate Screenshot", summary: "Add arrows, boxes, text and numbered steps to a screenshot.",
                 category: .images, symbol: "pencil.and.outline", keywords: ["markup", "draw", "arrow", "highlight", "steps", "crop"]) { AnnotateScreenshotTool() },
        ]
    }
}
