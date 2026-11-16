import CoreGraphics

/// Geometry for boxes drawn over a page preview. Every rect is in display space (normalized, top-left origin).
enum CanvasMath {
    enum Corner: CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing
    }

    static let minimumSide: CGFloat = 0.01

    /// The largest size with `aspect`'s proportions that fits in `container`.
    static func fitted(_ aspect: CGSize, in container: CGSize) -> CGSize {
        guard aspect.width > 0, aspect.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / aspect.width, container.height / aspect.height)
        return CGSize(width: aspect.width * scale, height: aspect.height * scale)
    }

    /// The rect spanned by two points, kept inside the page.
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).clampedToUnit
    }

    /// `rect` moved by (dx, dy), stopping at the page edges.
    static func moved(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        let x = min(max(rect.minX + dx, 0), max(1 - rect.width, 0))
        let y = min(max(rect.minY + dy, 0), max(1 - rect.height, 0))
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    static func point(_ corner: Corner, of rect: CGRect) -> CGPoint {
        switch corner {
        case .topLeading: CGPoint(x: rect.minX, y: rect.minY)
        case .topTrailing: CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeading: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomTrailing: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    static func opposite(_ corner: Corner) -> Corner {
        switch corner {
        case .topLeading: .bottomTrailing
        case .topTrailing: .bottomLeading
        case .bottomLeading: .topTrailing
        case .bottomTrailing: .topLeading
        }
    }

    /// `rect` with `corner` dragged by (dx, dy) while the opposite corner stays put.
    /// `keepsAspect` keeps the width-to-height ratio the rect started with.
    static func resized(_ rect: CGRect, corner: Corner, dx: CGFloat, dy: CGFloat, keepsAspect: Bool = false) -> CGRect {
        let anchor = point(opposite(corner), of: rect)
        let start = point(corner, of: rect)
        var target = CGPoint(x: min(max(start.x + dx, 0), 1), y: min(max(start.y + dy, 0), 1))
        let signX: CGFloat = start.x >= anchor.x ? 1 : -1
        let signY: CGFloat = start.y >= anchor.y ? 1 : -1
        // Never let the dragged corner cross over the anchor.
        var width = max((target.x - anchor.x) * signX, minimumSide)
        var height = max((target.y - anchor.y) * signY, minimumSide)
        if keepsAspect, rect.width > 0, rect.height > 0 {
            let ratio = rect.width / rect.height
            height = width / ratio
            let roomY = signY > 0 ? 1 - anchor.y : anchor.y
            let roomX = signX > 0 ? 1 - anchor.x : anchor.x
            if height > roomY { height = roomY; width = height * ratio }
            if width > roomX { width = roomX; height = width / ratio }
        }
        target = CGPoint(x: anchor.x + width * signX, y: anchor.y + height * signY)
        return Self.rect(from: anchor, to: target)
    }
}
