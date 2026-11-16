import CoreGraphics

enum CropAspect: String, CaseIterable, Identifiable {
    case free, wide, tall, square, classic, portrait
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: "Free"
        case .wide: "16:9"
        case .tall: "9:16"
        case .square: "1:1"
        case .classic: "4:3"
        case .portrait: "4:5"
        }
    }
    /// Width / height in pixels, nil for free.
    var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .wide: 16.0 / 9
        case .tall: 9.0 / 16
        case .square: 1
        case .classic: 4.0 / 3
        case .portrait: 4.0 / 5
        }
    }
}

/// Crop rectangles normalised to 0...1 with a top-left origin, on a picture `pictureAspect` (w / h) wide.
enum CropMath {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    static let minimumSide: CGFloat = 0.05

    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    /// Normalised width / height for a pixel ratio.
    static func normalisedRatio(_ ratio: CGFloat, pictureAspect: CGFloat) -> CGFloat { ratio / pictureAspect }

    /// Largest centred rect with `ratio`, or the full picture for free.
    static func fitted(_ aspect: CropAspect, pictureAspect: CGFloat) -> CGRect {
        guard let ratio = aspect.ratio, pictureAspect > 0 else { return full }
        let r = normalisedRatio(ratio, pictureAspect: pictureAspect)
        let size = r >= 1 ? CGSize(width: 1, height: 1 / r) : CGSize(width: r, height: 1)
        return CGRect(x: (1 - size.width) / 2, y: (1 - size.height) / 2, width: size.width, height: size.height)
    }

    /// Moves `rect` by `delta`, keeping it inside the picture.
    static func moved(_ rect: CGRect, by delta: CGSize) -> CGRect {
        var result = rect
        result.origin.x = min(max(rect.minX + delta.width, 0), 1 - rect.width)
        result.origin.y = min(max(rect.minY + delta.height, 0), 1 - rect.height)
        return result
    }

    /// Drags `corner` of `rect` to `point`; the opposite corner stays fixed.
    static func resized(_ rect: CGRect, corner: Corner, to point: CGPoint, aspect: CropAspect, pictureAspect: CGFloat) -> CGRect {
        let anchor: CGPoint
        switch corner {
        case .topLeft: anchor = CGPoint(x: rect.maxX, y: rect.maxY)
        case .topRight: anchor = CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomLeft: anchor = CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomRight: anchor = CGPoint(x: rect.minX, y: rect.minY)
        }
        let goesLeft = corner == .topLeft || corner == .bottomLeft
        let goesUp = corner == .topLeft || corner == .topRight
        let roomX = goesLeft ? anchor.x : 1 - anchor.x
        let roomY = goesUp ? anchor.y : 1 - anchor.y
        var w = min(max(goesLeft ? anchor.x - point.x : point.x - anchor.x, minimumSide), roomX)
        var h = min(max(goesUp ? anchor.y - point.y : point.y - anchor.y, minimumSide), roomY)
        if let ratio = aspect.ratio, pictureAspect > 0 {
            let r = normalisedRatio(ratio, pictureAspect: pictureAspect)
            w = max(w, h * r)
            h = w / r
            if w > roomX { w = roomX; h = w / r }
            if h > roomY { h = roomY; w = h * r }
        }
        return CGRect(x: goesLeft ? anchor.x - w : anchor.x, y: goesUp ? anchor.y - h : anchor.y, width: w, height: h)
    }
}
