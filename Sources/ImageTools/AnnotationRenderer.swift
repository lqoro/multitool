import AppKit
import CoreGraphics
import KitCore

enum AnnotationRenderer {
    static func stepRadius(_ fontSize: CGFloat) -> CGFloat { fontSize * 0.85 }
    static func highlighterWidth(_ width: CGFloat) -> CGFloat { max(width * 4, 14) }

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }

    static func textSize(_ text: String, fontSize: CGFloat) -> CGSize {
        let size = NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font(fontSize)]).size()
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    /// Draws `annotations` (except blur, which is applied to the image itself) into a context whose
    /// coordinates are image pixels with y pointing down. `shadowScale` converts pixel sizes to the
    /// context's device space, since shadows ignore the transform.
    static func draw(_ annotations: [Annotation], in context: CGContext, shadowScale: CGFloat = 1) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        for annotation in annotations where !annotation.isBlur {
            context.saveGState()
            draw(annotation, in: context, shadowScale: shadowScale)
            context.restoreGState()
        }
    }

    private static func draw(_ annotation: Annotation, in context: CGContext, shadowScale: CGFloat) {
        let style = annotation.style
        if style.shadow, !isHighlighter(annotation) {
            let blur = max(style.width, 4) * 1.2 * shadowScale
            context.setShadow(offset: CGSize(width: 0, height: -blur * 0.4), blur: blur, color: RGBA(r: 0, g: 0, b: 0, a: 0.45).cgColor)
        }
        context.setStrokeColor(style.color.cgColor)
        context.setFillColor(style.color.cgColor)
        context.setLineWidth(style.width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch annotation.shape {
        case .arrow(let a, let b):
            drawArrow(from: a, to: b, width: style.width, in: context)
        case .line(let a, let b):
            context.strokeLineSegments(between: [a, b])
        case .rectangle(let rect):
            context.stroke(rect)
        case .ellipse(let rect):
            context.strokeEllipse(in: rect)
        case .text(let point, let text):
            var attributes: [NSAttributedString.Key: Any] = [.font: font(style.fontSize), .foregroundColor: NSColor(cgColor: style.color.cgColor) ?? .red]
            if style.shadow {
                let shadow = NSShadow()
                shadow.shadowBlurRadius = style.fontSize * 0.15
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
                attributes[.shadow] = shadow
                context.setShadow(offset: .zero, blur: 0, color: nil)
            }
            NSAttributedString(string: text, attributes: attributes).draw(at: point)
        case .highlighter(let points):
            context.setBlendMode(.multiply)
            context.setStrokeColor(RGBA(r: style.color.r, g: style.color.g, b: style.color.b, a: 0.4).cgColor)
            context.setLineWidth(highlighterWidth(style.width))
            context.setLineCap(.square)
            stroke(points, in: context)
        case .pen(let points):
            stroke(points, in: context)
        case .step(let center, let number):
            let radius = stepRadius(style.fontSize)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
            context.setShadow(offset: .zero, blur: 0, color: nil)
            let label = NSAttributedString(string: "\(number)", attributes: [
                .font: font(style.fontSize), .foregroundColor: style.color.relativeLuminance > 0.6 ? NSColor.black : NSColor.white,
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        case .blur:
            break
        }
    }

    private static func isHighlighter(_ annotation: Annotation) -> Bool {
        if case .highlighter = annotation.shape { true } else { false }
    }

    private static func stroke(_ points: [CGPoint], in context: CGContext) {
        guard let first = points.first else { return }
        context.move(to: first)
        if points.count == 1 { context.addLine(to: first) }
        points.dropFirst().forEach { context.addLine(to: $0) }
        context.strokePath()
    }

    private static func drawArrow(from a: CGPoint, to b: CGPoint, width: CGFloat, in context: CGContext) {
        let angle = atan2(b.y - a.y, b.x - a.x)
        let length = hypot(b.x - a.x, b.y - a.y)
        let head = min(max(width * 4, 14), length * 0.6)
        let spread = CGFloat.pi / 7
        let base = CGPoint(x: b.x - cos(angle) * head * 0.8, y: b.y - sin(angle) * head * 0.8)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.strokeLineSegments(between: [a, base])
        context.move(to: b)
        context.addLine(to: CGPoint(x: b.x - cos(angle - spread) * head, y: b.y - sin(angle - spread) * head))
        context.addLine(to: CGPoint(x: b.x - cos(angle + spread) * head, y: b.y - sin(angle + spread) * head))
        context.closePath()
        context.fillPath()
        context.endTransparencyLayer()
    }

    /// The base image with blur regions applied (they hide the image, never other marks).
    static func coveredBase(_ base: CGImage, annotations: [Annotation]) throws -> CGImage {
        var image = base
        for annotation in annotations {
            if case .blur(let rect, let style) = annotation.shape {
                image = try ImageOps.covering(image, regions: [rect], style: style, strength: 0.7)
            }
        }
        return image
    }

    /// Full-resolution result: blur applied, marks drawn, then cropped.
    static func render(base: CGImage, document: AnnotationDocument) throws -> CGImage {
        let covered = try coveredBase(base, annotations: document.annotations)
        let context = try ImageOps.makeContext(width: base.width, height: base.height, like: base, alpha: ImageOps.hasAlpha(base))
        let height = CGFloat(base.height)
        context.draw(covered, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        draw(document.annotations, in: context)
        let full = try ImageOps.finish(context)
        guard let crop = document.crop else { return full }
        let area = crop.integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !area.isEmpty, let cropped = full.cropping(to: area) else { throw ToolError("The crop area is outside the image.") }
        return cropped
    }
}
