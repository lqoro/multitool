import AppKit
import SwiftUI

/// The drawing surface of Annotate Screenshot. Edits go through `commit`, which records undo.
struct AnnotateCanvas: View {
    /// Image shown underneath (blur regions already applied).
    let base: CGImage
    let document: AnnotationDocument
    @Binding var selection: Annotation.ID?
    @Binding var tool: MarkTool
    let style: AnnotationStyle
    let blurStyle: CoverStyle
    let commit: ((inout AnnotationDocument) -> Void) -> Void

    @State private var draft: Annotation?
    @State private var draftCrop: CGRect?
    @State private var moving: Annotation?
    @State private var points: [CGPoint] = []
    @FocusState private var focused: Bool

    private var imageBounds: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }

    var body: some View {
        GeometryReader { geometry in
            let mapping = FitMapping(imageSize: imageBounds.size, in: geometry.size)
            Canvas { context, _ in
                context.draw(Image(decorative: base, scale: 1), in: mapping.frame)
                let shown = shownAnnotations
                context.withCGContext { cg in
                    cg.translateBy(x: mapping.frame.minX, y: mapping.frame.minY)
                    cg.scaleBy(x: mapping.scale, y: mapping.scale)
                    AnnotationRenderer.draw(shown, in: cg, shadowScale: mapping.scale)
                }
                for annotation in shown where annotation.isBlur || annotation.id == selection {
                    let rect = mapping.toView(annotation.bounds).insetBy(dx: -3, dy: -3)
                    context.stroke(Path(rect), with: .color(annotation.id == selection ? .accentColor : .white),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
                if let crop = draftCrop ?? document.crop {
                    var outside = Path(mapping.frame)
                    outside.addRect(mapping.toView(crop))
                    context.fill(outside, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
                    context.stroke(Path(mapping.toView(crop)), with: .color(.white), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(mapping))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let selection else { return .ignored }
            commit { $0.annotations.removeAll { $0.id == selection } }
            self.selection = nil
            return .handled
        }
        .onKeyPress(.escape) {
            selection = nil
            return .handled
        }
        .onKeyPress { press in
            guard press.modifiers.isEmpty, let tool = MarkTool.allCases.first(where: { String($0.key) == press.characters.lowercased() }) else {
                return .ignored
            }
            self.tool = tool
            return .handled
        }
    }

    private var shownAnnotations: [Annotation] {
        var list = document.annotations
        if let draft {
            if let index = list.firstIndex(where: { $0.id == draft.id }) { list[index] = draft } else { list.append(draft) }
        }
        return list
    }

    private func dragGesture(_ mapping: FitMapping) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                focused = true
                changed(start: clamp(mapping.toImage(value.startLocation)), now: clamp(mapping.toImage(value.location)), mapping: mapping)
            }
            .onEnded { value in
                ended(start: clamp(mapping.toImage(value.startLocation)), end: clamp(mapping.toImage(value.location)), mapping: mapping)
            }
    }

    private func changed(start: CGPoint, now: CGPoint, mapping: FitMapping) {
        let shift = NSEvent.modifierFlags.contains(.shift)
        switch tool {
        case .select:
            if moving == nil, draft == nil {
                selection = document.hit(start, tolerance: 8 / mapping.scale)
                moving = document.annotations.first { $0.id == selection }
            }
            if let moving { draft = moving.offset(by: CGSize(width: now.x - start.x, height: now.y - start.y)) }
        case .arrow, .line:
            let end = shift ? RegionGeometry.snapped(from: start, to: now) : now
            draft = make(tool == .arrow ? .arrow(start, end) : .line(start, end))
        case .rectangle, .ellipse, .blur:
            var rect = RegionGeometry.rect(from: start, to: now)
            if shift { rect.size = CGSize(width: max(rect.width, rect.height), height: max(rect.width, rect.height)) }
            draft = make(tool == .rectangle ? .rectangle(rect) : tool == .ellipse ? .ellipse(rect) : .blur(rect, blurStyle))
        case .crop:
            draftCrop = RegionGeometry.rect(from: start, to: now)
        case .pen, .highlighter:
            if points.isEmpty { points = [start] }
            points.append(now)
            draft = make(tool == .pen ? .pen(points) : .highlighter(points))
        case .text, .step:
            break
        }
    }

    private func ended(start: CGPoint, end: CGPoint, mapping: FitMapping) {
        defer { draft = nil; draftCrop = nil; moving = nil; points = [] }
        let dragged = hypot(end.x - start.x, end.y - start.y) * mapping.scale > 3
        switch tool {
        case .select:
            guard let draft, let moving, draft != moving else { return }
            commit { document in
                if let index = document.annotations.firstIndex(where: { $0.id == draft.id }) { document.annotations[index] = draft }
            }
        case .crop:
            guard dragged, let crop = draftCrop, crop.width >= 4, crop.height >= 4 else { return }
            commit { $0.crop = crop }
        case .text:
            let mark = make(.text(CGPoint(x: end.x, y: end.y - style.fontSize * 0.6), "Text"))
            commit { $0.annotations.append(mark) }
            selection = mark.id
        case .step:
            let mark = make(.step(end, document.nextStepNumber))
            commit { $0.annotations.append(mark) }
            selection = mark.id
        default:
            guard dragged, let draft else { return }
            commit { $0.annotations.append(draft) }
            selection = draft.id
        }
    }

    private func make(_ shape: Annotation.Shape) -> Annotation {
        Annotation(id: draft?.id ?? UUID(), shape: shape, style: style)
    }

    private func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), imageBounds.maxX), y: min(max(point.y, 0), imageBounds.maxY))
    }
}
