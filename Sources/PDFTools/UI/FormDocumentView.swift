import SwiftUI
import PDFKit

/// PDFKit's own view, so form fields can be typed into directly. In placing mode a click hands the
/// clicked page and point (page space) to `onPlace` instead.
struct FormDocumentView: NSViewRepresentable {
    let document: PDFDocument
    let placing: Bool
    /// Changes whenever fields are edited from outside the view, so it redraws.
    let revision: Int
    /// Scrolls to this widget when it changes.
    let focus: PDFAnnotation?
    let onPlace: (PDFPage, CGPoint) -> Void

    final class PlacingPDFView: PDFView {
        var placeHandler: ((PDFPage, CGPoint) -> Void)?

        override func mouseDown(with event: NSEvent) {
            guard let placeHandler else { return super.mouseDown(with: event) }
            let point = convert(event.locationInWindow, from: nil)
            guard let page = page(for: point, nearest: true) else { return }
            placeHandler(page, convert(point, to: page))
            annotationsChanged(on: page)
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            if placeHandler != nil { addCursorRect(bounds, cursor: .crosshair) }
        }
    }

    final class Coordinator {
        var focused: PDFAnnotation?
        var revision = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PlacingPDFView {
        let view = PlacingPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .underPageBackgroundColor
        view.document = document
        return view
    }

    func updateNSView(_ view: PlacingPDFView, context: Context) {
        if view.document !== document { view.document = document }
        view.placeHandler = placing ? onPlace : nil
        view.window?.invalidateCursorRects(for: view)
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.needsDisplay = true
            view.documentView?.needsDisplay = true
        }
        if let focus, focus !== context.coordinator.focused, let page = focus.page {
            context.coordinator.focused = focus
            view.go(to: focus.bounds.insetBy(dx: -40, dy: -40), on: page)
        }
    }
}
