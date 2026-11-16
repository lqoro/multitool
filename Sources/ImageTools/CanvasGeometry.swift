import CoreGraphics

/// Maps between an image's pixel space (origin top-left) and the rect it is shown in when fitted,
/// centred, into a view.
struct FitMapping: Equatable {
    let imageSize: CGSize
    let frame: CGRect

    init(imageSize: CGSize, in container: CGSize) {
        self.imageSize = imageSize
        let scale = imageSize.width > 0 && imageSize.height > 0
            ? max(min(container.width / imageSize.width, container.height / imageSize.height), 0.0001) : 1
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        frame = CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2, width: size.width, height: size.height)
    }

    var scale: CGFloat { frame.width / max(imageSize.width, 1) }

    func toImage(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - frame.minX) / scale, y: (point.y - frame.minY) / scale)
    }

    func toView(_ point: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + point.x * scale, y: frame.minY + point.y * scale)
    }

    func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    /// View point to 0...1 units of the image.
    func toUnit(_ point: CGPoint) -> CGPoint {
        let p = toImage(point)
        return CGPoint(x: p.x / max(imageSize.width, 1), y: p.y / max(imageSize.height, 1))
    }

    func unitToView(_ rect: CGRect) -> CGRect {
        toView(CGRect(x: rect.minX * imageSize.width, y: rect.minY * imageSize.height,
                      width: rect.width * imageSize.width, height: rect.height * imageSize.height))
    }
}

/// The part of a rectangle a drag grabs.
enum RegionHandle: Equatable, CaseIterable {
    case move, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
}

enum RegionGeometry {
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Edge or corner within `tolerance` of `point`, `.move` inside the rect, nil outside.
    static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat) -> RegionHandle? {
        guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return nil }
        let left = abs(point.x - rect.minX) <= tolerance, right = abs(point.x - rect.maxX) <= tolerance
        let top = abs(point.y - rect.minY) <= tolerance, bottom = abs(point.y - rect.maxY) <= tolerance
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return .move
        }
    }

    /// `rect` after dragging `handle` by `translation`, kept inside `bounds` and at least `minSize`.
    static func applying(_ handle: RegionHandle, translation t: CGSize, to rect: CGRect, bounds: CGRect, minSize: CGFloat) -> CGRect {
        if handle == .move {
            let x = min(max(rect.minX + t.width, bounds.minX), bounds.maxX - rect.width)
            let y = min(max(rect.minY + t.height, bounds.minY), bounds.maxY - rect.height)
            return CGRect(x: x, y: y, width: rect.width, height: rect.height)
        }
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if [.left, .topLeft, .bottomLeft].contains(handle) { minX = min(max(minX + t.width, bounds.minX), maxX - minSize) }
        if [.right, .topRight, .bottomRight].contains(handle) { maxX = max(min(maxX + t.width, bounds.maxX), minX + minSize) }
        if [.top, .topLeft, .topRight].contains(handle) { minY = min(max(minY + t.height, bounds.minY), maxY - minSize) }
        if [.bottom, .bottomLeft, .bottomRight].contains(handle) { maxY = max(min(maxY + t.height, bounds.maxY), minY + minSize) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// End point snapped so the line from `start` is horizontal, vertical or at 45°.
    static func snapped(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return end }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
    }
}
