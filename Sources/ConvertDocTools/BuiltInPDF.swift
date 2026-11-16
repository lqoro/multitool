import AppKit
import KitCore

/// Typesets an attributed string into a paginated PDF with TextKit. Used as the built-in engine.
enum BuiltInPDF {
    @MainActor
    static func render(_ text: NSAttributedString, paper: CGSize, margin: CGFloat = 54) throws -> Data {
        let prepared = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: prepared.length)
        prepared.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            if value == nil { prepared.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        }
        // Pictures wider than the text area would be cut off; shrink them to fit.
        let contentSize = CGSize(width: paper.width - margin * 2, height: paper.height - margin * 2)
        prepared.enumerateAttribute(.attachment, in: whole) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let bounds = attachment.bounds.isEmpty ? (attachment.image?.size ?? .zero) : attachment.bounds.size
            guard bounds.width > 0, bounds.height > 0 else { return }
            let scale = min(1, contentSize.width / bounds.width, contentSize.height / bounds.height)
            attachment.bounds = CGRect(origin: .zero, size: CGSize(width: bounds.width * scale, height: bounds.height * scale))
        }

        let storage = NSTextStorage(attributedString: prepared)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = []
        repeat {
            let container = NSTextContainer(size: contentSize)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            layout.ensureLayout(for: container)
            containers.append(container)
            if layout.glyphRange(for: container).length == 0 { break }
        } while NSMaxRange(layout.glyphRange(for: containers[containers.count - 1])) < layout.numberOfGlyphs && containers.count < 3000

        let output = NSMutableData()
        var box = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: output), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw ToolError("Could not create the PDF.")
        }
        let appearance = NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
        appearance.performAsCurrentDrawingAppearance {
            for container in containers {
                context.beginPDFPage(nil)
                context.saveGState()
                context.translateBy(x: margin, y: paper.height - margin)
                context.scaleBy(x: 1, y: -1)
                let previous = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                let range = layout.glyphRange(for: container)
                layout.drawBackground(forGlyphRange: range, at: .zero)
                layout.drawGlyphs(forGlyphRange: range, at: .zero)
                NSGraphicsContext.current = previous
                context.restoreGState()
                context.endPDFPage()
            }
        }
        context.closePDF()
        guard layout.numberOfGlyphs > 0 || prepared.length == 0 else { throw ToolError("The document could not be typeset.") }
        return output as Data
    }
}
