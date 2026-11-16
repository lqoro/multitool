import SwiftUI
import PDFKit

/// A box shown over a page preview. `rect` is in display space.
struct CanvasBox: Identifiable, Equatable {
    let id: UUID
    var rect: CGRect
    var keepsAspect = false
}

/// One page drawn to fit, with boxes on top that can be moved and resized by their corners.
/// When `onDraw` is set, dragging on the page draws a new box.
struct PageCanvas<BoxView: View>: View {
    let page: PDFPage
    let boxes: [CanvasBox]
    var selection: UUID?
    var onDraw: ((CGRect) -> Void)?
    var onSelect: (UUID?) -> Void = { _ in }
    var onChange: (UUID, CGRect) -> Void = { _, _ in }
    @ViewBuilder let boxView: (CanvasBox, Bool) -> BoxView

    @State private var image: NSImage?
    @State private var drawing: CGRect?
    @State private var dragStart: CGRect?

    var body: some View {
        GeometryReader { geometry in
            let size = CanvasMath.fitted(PageGeometry.displaySize(of: page), in: geometry.size)
            ZStack(alignment: .topLeading) {
                Group {
                    if let image { Image(nsImage: image).resizable() } else { Color.white }
                }
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)

                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(nil) }
                    .gesture(drawGesture(size), including: onDraw == nil ? .none : .all)

                ForEach(boxes) { box in
                    boxLayer(box, size: size)
                }

                if let drawing {
                    let frame = denormalized(drawing, size)
                    Rectangle()
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .task(id: ObjectIdentifier(page)) {
            image = page.thumbnail(of: NSSize(width: 1600, height: 1600), for: .cropBox)
        }
    }

    private func denormalized(_ rect: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
    }

    private func drawGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                let start = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                let end = CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                drawing = CanvasMath.rect(from: start, to: end)
            }
            .onEnded { _ in
                if let drawing, drawing.width > 0.005, drawing.height > 0.005 { onDraw?(drawing) }
                drawing = nil
            }
    }

    @ViewBuilder
    private func boxLayer(_ box: CanvasBox, size: CGSize) -> some View {
        let frame = denormalized(box.rect, size)
        let selected = box.id == selection
        boxView(box, selected)
            .frame(width: max(frame.width, 1), height: max(frame.height, 1))
            .contentShape(Rectangle())
            .position(x: frame.midX, y: frame.midY)
            .onTapGesture { onSelect(box.id) }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let start = dragStart ?? box.rect
                        dragStart = start
                        onSelect(box.id)
                        onChange(box.id, CanvasMath.moved(start, dx: value.translation.width / size.width, dy: value.translation.height / size.height))
                    }
                    .onEnded { _ in dragStart = nil }
            )
        if selected {
            ForEach(CanvasMath.Corner.allCases, id: \.self) { corner in
                let point = CanvasMath.point(corner, of: box.rect)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .position(x: point.x * size.width, y: point.y * size.height)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let start = dragStart ?? box.rect
                                dragStart = start
                                onChange(box.id, CanvasMath.resized(start, corner: corner,
                                                                    dx: value.translation.width / size.width,
                                                                    dy: value.translation.height / size.height,
                                                                    keepsAspect: box.keepsAspect))
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
        }
    }
}

/// "‹  Page 3 of 12  ›"
struct PageNavigator: View {
    @Binding var index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Button { index = max(index - 1, 0) } label: { Image(systemName: "chevron.left") }
                .disabled(index <= 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
            Text("Page \(index + 1) of \(count)").monospacedDigit().frame(minWidth: 100)
            Button { index = min(index + 1, count - 1) } label: { Image(systemName: "chevron.right") }
                .disabled(index >= count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .controlSize(.small)
    }
}
