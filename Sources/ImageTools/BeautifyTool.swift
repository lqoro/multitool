import KitCore
import SwiftUI
import UniformTypeIdentifiers

enum FrameBackground: Equatable, Sendable {
    case gradient(RGBA, RGBA)
    case solid(RGBA)
    /// Drawn to fill the canvas (cropped, never stretched).
    case image(URL)
    case transparent
}

enum FrameAspect: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto", wide = "16:9", square = "1:1", portrait = "4:5", story = "9:16"

    var id: String { rawValue }

    /// Width divided by height; nil follows the screenshot.
    var ratio: Double? {
        switch self {
        case .auto: nil
        case .wide: 16.0 / 9
        case .square: 1
        case .portrait: 4.0 / 5
        case .story: 9.0 / 16
        }
    }
}

struct FrameStyle: Equatable, Sendable {
    var background: FrameBackground = .gradient(Beautify.presets[0].top, Beautify.presets[0].bottom)
    var aspect: FrameAspect = .auto
    /// Fractions of the screenshot's longer side, so a preview looks like the full-size result.
    var padding = 0.08
    var cornerRadius = 0.015
    /// 0...1
    var shadow = 0.5
}

enum Beautify {
    static let presets: [(name: String, top: RGBA, bottom: RGBA)] = [
        ("Soft Light", RGBA(hex: "#F4F6FB")!, RGBA(hex: "#DCE3EE")!),
        ("Graphite", RGBA(hex: "#4A4F58")!, RGBA(hex: "#1B1D21")!),
        ("Accent Blue", RGBA(hex: "#5B9BFF")!, RGBA(hex: "#3A4FD8")!),
        ("Sunset", RGBA(hex: "#FFB36B")!, RGBA(hex: "#E8507A")!),
        ("Mint", RGBA(hex: "#A8F0D1")!, RGBA(hex: "#3BAA9C")!),
    ]

    /// Canvas size for a `width` x `height` screenshot with `padding` pixels on each side, widened or
    /// heightened (never cropped) to match the aspect ratio.
    static func canvasSize(width: Int, height: Int, padding: Int, aspect: FrameAspect) -> (width: Int, height: Int) {
        var w = Double(width + 2 * padding), h = Double(height + 2 * padding)
        if let ratio = aspect.ratio {
            if w / h < ratio { w = h * ratio } else { h = w / ratio }
        }
        return (Int(w.rounded()), Int(h.rounded()))
    }

    static func render(_ shot: CGImage, style: FrameStyle, backgroundImage: CGImage? = nil) throws -> CGImage {
        let longer = Double(max(shot.width, shot.height))
        let padding = Int((style.padding * longer).rounded())
        let size = canvasSize(width: shot.width, height: shot.height, padding: padding, aspect: style.aspect)
        let context = try ImageOps.makeContext(width: size.width, height: size.height, alpha: true)
        let canvas = CGRect(x: 0, y: 0, width: size.width, height: size.height)

        switch style.background {
        case .gradient(let top, let bottom):
            let gradient = CGGradient(colorsSpace: ImageOps.sRGB, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.maxY), end: CGPoint(x: canvas.maxX, y: 0), options: [])
        case .solid(let color):
            context.setFillColor(color.cgColor)
            context.fill(canvas)
        case .image:
            if let backgroundImage { context.draw(backgroundImage, in: aspectFill(backgroundImage, into: canvas)) }
        case .transparent:
            break
        }

        let frame = CGRect(x: (size.width - shot.width) / 2, y: (size.height - shot.height) / 2, width: shot.width, height: shot.height)
        let radius = style.cornerRadius * longer
        let rounded = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if style.shadow > 0 {
            context.saveGState()
            let blur = longer * 0.035 * style.shadow
            context.setShadow(offset: CGSize(width: 0, height: -blur * 0.35), blur: blur, color: RGBA(r: 0, g: 0, b: 0, a: 0.55 * style.shadow).cgColor)
            context.addPath(rounded)
            context.setFillColor(RGBA.white.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        context.saveGState()
        context.addPath(rounded)
        context.clip()
        // A see-through screenshot would show the white shadow plate; clear it first.
        context.clear(frame)
        context.draw(shot, in: frame)
        context.restoreGState()
        return try ImageOps.finish(context)
    }

    static func aspectFill(_ image: CGImage, into rect: CGRect) -> CGRect {
        let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }
}

struct BeautifyTool: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case preset = "Gradient", solid = "Colour", image = "Image", transparent = "Transparent"
        var id: String { rawValue }
    }

    @StateObject private var model = BatchModel()
    @State private var kind: Kind = .preset
    @State private var preset = 0
    @State private var solid = Color(.sRGB, red: 0.93, green: 0.94, blue: 0.96)
    @State private var backgroundURL: URL?
    @State private var aspect: FrameAspect = .auto
    @State private var padding = 0.08
    @State private var cornerRadius = 0.015
    @State private var shadow = 0.5

    private var style: FrameStyle {
        var style = FrameStyle(aspect: aspect, padding: padding, cornerRadius: cornerRadius, shadow: shadow)
        switch kind {
        case .preset: style.background = .gradient(Beautify.presets[preset].top, Beautify.presets[preset].bottom)
        case .solid: style.background = .solid(RGBA(solid))
        case .image: style.background = backgroundURL.map(FrameBackground.image) ?? .transparent
        case .transparent: style.background = .transparent
        }
        return style
    }

    var body: some View {
        let style = style
        BatchToolView(
            toolName: "Beautify Screenshot", accepts: ImageCodec.inputTypes, actionTitle: "Beautify",
            dropPrompt: "Drop screenshots", canRun: kind != .image || backgroundURL != nil, model: model
        ) {
            OptionsPanel {
                OptionRow("Background") {
                    Picker("Background", selection: $kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                }
                switch kind {
                case .preset:
                    OptionRow("Style") {
                        Picker("Style", selection: $preset) {
                            ForEach(Beautify.presets.indices, id: \.self) { Text(Beautify.presets[$0].name).tag($0) }
                        }
                        .fixedSize()
                    }
                case .solid:
                    OptionRow("Colour") { ColorPicker("Colour", selection: $solid, supportsOpacity: false) }
                case .image:
                    OptionRow(backgroundURL?.lastPathComponent ?? "No image chosen") {
                        Button("Choose…") { backgroundURL = Files.pick(types: [.image], multiple: false).first }
                    }
                case .transparent:
                    EmptyView()
                }
                OptionRow("Aspect ratio") {
                    Picker("Aspect ratio", selection: $aspect) { ForEach(FrameAspect.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                }
                OptionRow("Padding") { PercentSlider(value: $padding, range: 0...0.25) }
                OptionRow("Corners") { PercentSlider(value: $cornerRadius, range: 0...0.05) }
                OptionRow("Shadow") { PercentSlider(value: $shadow) }
                OptionNote("Saved as PNG at the screenshot's own resolution. The same look applies to every file.")
            }
        } preview: {
            BeforeAfterPreview(url: model.selectedURL, token: style, showsBefore: false, checkered: kind == .transparent,
                               afterCaption: { _ in "Preview" }) { thumbnail in
                try Beautify.render(thumbnail, style: style, backgroundImage: try Self.backgroundImage(for: style, maxPixel: 900))
            }
        } process: { job in
            try await offMain {
                let shot = try ImageCodec.load(job.input)
                let result = try Beautify.render(shot.image, style: style, backgroundImage: try Self.backgroundImage(for: style, maxPixel: nil))
                let output = Output.url(for: job.input, in: job.outputFolder, ext: ImageFormat.png.ext)
                try await ImageCodec.write(result, to: output, as: .png)
                return [output]
            }
        }
    }

    private static func backgroundImage(for style: FrameStyle, maxPixel: Int?) throws -> CGImage? {
        guard case .image(let url) = style.background else { return nil }
        if let maxPixel { return try ImageCodec.loadThumbnail(url, maxPixel: maxPixel) }
        return try ImageCodec.load(url).image
    }
}
