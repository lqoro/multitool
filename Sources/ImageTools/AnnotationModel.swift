import AppKit
import CoreGraphics

enum MarkTool: String, CaseIterable, Identifiable {
    case select, arrow, rectangle, ellipse, line, text, highlighter, step, pen, blur, crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: "Select"
        case .arrow: "Arrow"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .text: "Text"
        case .highlighter: "Highlighter"
        case .step: "Numbered Step"
        case .pen: "Pen"
        case .blur: "Blur"
        case .crop: "Crop"
        }
    }

    var key: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .line: "l"
        case .text: "t"
        case .highlighter: "h"
        case .step: "n"
        case .pen: "p"
        case .blur: "b"
        case .crop: "c"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .text: "textformat"
        case .highlighter: "highlighter"
        case .step: "1.circle"
        case .pen: "pencil.tip"
        case .blur: "drop"
        case .crop: "crop"
        }
    }
}

struct AnnotationStyle: Equatable {
    var color = RGBA(hex: "#FF3B30")!
    var width: CGFloat = 6
    var shadow = true
    var fontSize: CGFloat = 32
}

/// One mark on the image. Coordinates are image pixels, origin top-left.
struct Annotation: Identifiable, Equatable {
    enum Shape: Equatable {
        case arrow(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case text(CGPoint, String)
        case highlighter([CGPoint])
        case step(CGPoint, Int)
        case pen([CGPoint])
        case blur(CGRect, CoverStyle)
    }

    var id = UUID()
    var shape: Shape
    var style: AnnotationStyle

    var isBlur: Bool { if case .blur = shape { true } else { false } }

    var stepNumber: Int? { if case .step(_, let n) = shape { n } else { nil } }

    /// Area the mark covers, for hit testing and selection outlines.
    var bounds: CGRect {
        let pad = style.width / 2
        switch shape {
        case .arrow(let a, let b), .line(let a, let b):
            return RegionGeometry.rect(from: a, to: b).insetBy(dx: -pad - style.width * 2, dy: -pad - style.width * 2)
        case .rectangle(let r), .ellipse(let r), .blur(let r, _):
            return r.insetBy(dx: -pad, dy: -pad)
        case .text(let p, let text):
            return CGRect(origin: p, size: AnnotationRenderer.textSize(text, fontSize: style.fontSize))
        case .highlighter(let points), .pen(let points):
            let xs = points.map(\.x), ys = points.map(\.y)
            let w = self.isHighlighter ? AnnotationRenderer.highlighterWidth(style.width) : style.width
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
                .insetBy(dx: -w / 2, dy: -w / 2)
        case .step(let p, _):
            let r = AnnotationRenderer.stepRadius(style.fontSize)
            return CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
        }
    }

    private var isHighlighter: Bool { if case .highlighter = shape { true } else { false } }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch shape {
        case .arrow(let a, let b), .line(let a, let b):
            return Self.distance(from: point, toSegment: a, b) <= style.width / 2 + tolerance
        case .pen(let points), .highlighter(let points):
            let w = isHighlighter ? AnnotationRenderer.highlighterWidth(style.width) : style.width
            if points.count == 1 { return hypot(point.x - points[0].x, point.y - points[0].y) <= w / 2 + tolerance }
            return zip(points, points.dropFirst()).contains { Self.distance(from: point, toSegment: $0, $1) <= w / 2 + tolerance }
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    func offset(by d: CGSize) -> Annotation {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.width, y: p.y + d.height) }
        var copy = self
        switch shape {
        case .arrow(let a, let b): copy.shape = .arrow(move(a), move(b))
        case .line(let a, let b): copy.shape = .line(move(a), move(b))
        case .rectangle(let r): copy.shape = .rectangle(r.offsetBy(dx: d.width, dy: d.height))
        case .ellipse(let r): copy.shape = .ellipse(r.offsetBy(dx: d.width, dy: d.height))
        case .text(let p, let t): copy.shape = .text(move(p), t)
        case .highlighter(let points): copy.shape = .highlighter(points.map(move))
        case .step(let p, let n): copy.shape = .step(move(p), n)
        case .pen(let points): copy.shape = .pen(points.map(move))
        case .blur(let r, let s): copy.shape = .blur(r.offsetBy(dx: d.width, dy: d.height), s)
        }
        return copy
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Everything that undo restores.
struct AnnotationDocument: Equatable {
    var annotations: [Annotation] = []
    /// Pixel rect to keep, or nil for the whole image.
    var crop: CGRect?

    var nextStepNumber: Int { (annotations.compactMap(\.stepNumber).max() ?? 0) + 1 }

    /// Top-most annotation under `point`.
    func hit(_ point: CGPoint, tolerance: CGFloat) -> Annotation.ID? {
        annotations.last { $0.hitTest(point, tolerance: tolerance) }?.id
    }
}

/// Snapshot stack for undo.
struct UndoStack {
    private(set) var snapshots: [AnnotationDocument] = []
    static let limit = 100

    var canUndo: Bool { !snapshots.isEmpty }

    mutating func push(_ document: AnnotationDocument) {
        snapshots.append(document)
        if snapshots.count > Self.limit { snapshots.removeFirst() }
    }

    mutating func pop() -> AnnotationDocument? { snapshots.popLast() }
}
