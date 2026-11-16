import SwiftUI
import AVFoundation
import KitCore

enum VideoPreview {
    /// Whether AVFoundation can play `url` (MKV, WebM and AVI usually cannot).
    static func isPlayable(_ url: URL) async -> Bool {
        (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
    }

    /// One frame at `time` via FFmpeg, for formats the player cannot show. Rotation is applied.
    static func still(_ url: URL, at time: Double, maxShortSide: Int = 720) async throws -> NSImage {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temp) }
        let stream = (try? await FFmpeg.probe(url)).flatMap { VideoKit.videoStreamIndex($0) }
        try await FFmpeg.run(VideoArgs.frame(input: url.path, output: temp.path, time: time, format: .png, maxShortSide: maxShortSide, videoStream: stream))
        guard let image = NSImage(contentsOf: temp) else { throw ToolError("Could not make a preview frame.") }
        return image
    }

    /// Largest size with aspect `ratio` (width / height) that fits in `bounds`.
    static func fit(ratio: CGFloat, in bounds: CGSize) -> CGSize {
        guard ratio > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        return bounds.width / bounds.height > ratio
            ? CGSize(width: bounds.height * ratio, height: bounds.height)
            : CGSize(width: bounds.width, height: bounds.width / ratio)
    }
}

/// Player (or still image) turned and mirrored like `Orientation`, filling its bounds with the oriented picture.
struct OrientedPlayerView: NSViewRepresentable {
    let player: AVPlayer
    var still: NSImage?
    let orientation: Orientation

    func makeNSView(context: Context) -> OrientedPlayerNSView {
        let view = OrientedPlayerNSView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: OrientedPlayerNSView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.imageLayer.contents = still?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        view.orientation = orientation
    }
}

final class OrientedPlayerNSView: NSView {
    let playerLayer = AVPlayerLayer()
    let imageLayer = CALayer()
    var orientation = Orientation() { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        playerLayer.videoGravity = .resize
        imageLayer.contentsGravity = .resize
        layer?.addSublayer(playerLayer)
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = orientation.swapsSides ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        // Layers here are y-up, so a clockwise turn is a negative angle. Mirror after turning.
        var transform = CGAffineTransform(rotationAngle: -CGFloat(orientation.quarterTurns) * .pi / 2)
        transform = transform.concatenating(CGAffineTransform(scaleX: orientation.flipH ? -1 : 1, y: orientation.flipV ? -1 : 1))
        for sublayer in [playerLayer, imageLayer] {
            sublayer.setAffineTransform(.identity)
            sublayer.bounds = CGRect(origin: .zero, size: size)
            sublayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            sublayer.setAffineTransform(transform)
        }
        CATransaction.commit()
    }
}
