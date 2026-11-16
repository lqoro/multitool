import Foundation

enum ResizeMode: String, CaseIterable, Identifiable {
    case fit, bars, fill, stretch
    var id: String { rawValue }
}

enum FrameFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var ext: String { self == .jpeg ? "jpg" : rawValue }
}

/// Rotation in clockwise quarter turns followed by optional mirroring, as seen by the viewer.
struct Orientation: Equatable {
    var quarterTurns = 0
    var flipH = false
    var flipV = false

    var swapsSides: Bool { quarterTurns % 2 != 0 }
    var isIdentity: Bool { quarterTurns == 0 && !flipH && !flipV }

    /// Turns the picture as currently shown. A quarter turn exchanges the two mirror axes.
    func rotated(clockwise: Bool) -> Orientation {
        Orientation(quarterTurns: (quarterTurns + (clockwise ? 1 : 3)) % 4, flipH: flipV, flipV: flipH)
    }

    var filters: [String] {
        var list: [String] = []
        switch quarterTurns {
        case 1: list.append("transpose=1")
        case 2: list += ["hflip", "vflip"]
        case 3: list.append("transpose=2")
        default: break
        }
        if flipH { list.append("hflip") }
        if flipV { list.append("vflip") }
        return list
    }
}

struct MergeClip: Equatable {
    var hasAudio: Bool
    var duration: Double
}

extension VideoArgs {
    // MARK: Resize

    static func resizeFilter(width: Int, height: Int, mode: ResizeMode) -> String {
        let w = VideoKit.even(width), h = VideoKit.even(height)
        switch mode {
        case .fit: return "scale=\(w):\(h):force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1"
        case .bars: return "scale=\(w):\(h):force_original_aspect_ratio=decrease:force_divisible_by=2,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2:black,setsar=1"
        case .fill: return "scale=\(w):\(h):force_original_aspect_ratio=increase,crop=\(w):\(h),setsar=1"
        case .stretch: return "scale=\(w):\(h),setsar=1"
        }
    }

    static func resize(input: String, output: String, ext: String, width: Int, height: Int, mode: ResizeMode, sourceAudio: String?) -> [String] {
        ["-i", input, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn", "-vf", resizeFilter(width: width, height: height, mode: mode)]
            + videoEncoder(.h264, .high) + passthroughAudio(sourceCodec: sourceAudio, ext: ext) + faststart(ext: ext) + [output]
    }

    // MARK: Crop & rotate

    /// Pixel crop for a normalised rect (0...1, top-left origin) on a `width` x `height` picture.
    /// Sizes are even and the rect stays inside the picture.
    static func pixelCrop(_ rect: CGRect, width: Int, height: Int) -> (x: Int, y: Int, w: Int, h: Int) {
        let w = min(VideoKit.even(Int((rect.width * CGFloat(width)).rounded())), VideoKit.even(width))
        let h = min(VideoKit.even(Int((rect.height * CGFloat(height)).rounded())), VideoKit.even(height))
        let x = min(max(Int((rect.minX * CGFloat(width)).rounded()), 0), width - w)
        let y = min(max(Int((rect.minY * CGFloat(height)).rounded()), 0), height - h)
        return (x, y, w, h)
    }

    /// `crop` is in the oriented picture (`orientedWidth` x `orientedHeight`), i.e. after rotation and flips.
    static func cropRotate(
        input: String, output: String, ext: String, orientation: Orientation,
        crop: CGRect, orientedWidth: Int, orientedHeight: Int, sourceAudio: String?
    ) -> [String] {
        var filters = orientation.filters
        let isFull = crop.minX <= 0.0005 && crop.minY <= 0.0005 && crop.width >= 0.999 && crop.height >= 0.999
        if !isFull {
            let box = pixelCrop(crop, width: orientedWidth, height: orientedHeight)
            filters.append("crop=\(box.w):\(box.h):\(box.x):\(box.y)")
        }
        // Keeps odd-sized sources encodable when nothing else changed the size.
        filters.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
        return ["-i", input, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn", "-vf", filters.joined(separator: ",")]
            + videoEncoder(.h264, .high) + passthroughAudio(sourceCodec: sourceAudio, ext: ext) + faststart(ext: ext) + [output]
    }

    // MARK: Frames

    private static func mapArgs(_ videoStream: Int?) -> [String] {
        videoStream.map { ["-map", "0:\($0)"] } ?? []
    }

    private static func frameOptions(format: FrameFormat, maxShortSide: Int?) -> [String] {
        var args: [String] = []
        if let maxShortSide { args += ["-vf", capShortSide(maxShortSide)] }
        if format == .jpeg { args += ["-q:v", "2"] }
        return args
    }

    /// One still at `time`. HEIC is written by the caller from a PNG, so `format` is png or jpeg here.
    /// `videoStream` is the real video stream's index (see `VideoKit.videoStreamIndex`), so cover art is never picked.
    static func frame(input: String, output: String, time: Double, format: FrameFormat, maxShortSide: Int?, videoStream: Int? = nil) -> [String] {
        ["-ss", VideoKit.seconds(time), "-i", input] + mapArgs(videoStream) + ["-frames:v", "1", "-update", "1"]
            + frameOptions(format: format, maxShortSide: maxShortSide) + [output]
    }

    /// A still every `interval` seconds; `pattern` contains `%04d`.
    static func framesEvery(input: String, pattern: String, interval: Double, format: FrameFormat, maxShortSide: Int?, videoStream: Int? = nil) -> [String] {
        var args = ["-i", input] + mapArgs(videoStream) + ["-an"]
        var filter = "fps=1/\(fmt(interval))"
        if let maxShortSide { filter += "," + capShortSide(maxShortSide) }
        args += ["-vf", filter, "-fps_mode", "vfr"]
        if format == .jpeg { args += ["-q:v", "2"] }
        return args + [pattern]
    }

    /// Times of `count` stills spread evenly over `duration` (centre of each equal slice).
    static func evenlySpacedTimes(duration: Double, count: Int) -> [Double] {
        guard count > 0, duration > 0 else { return [] }
        return (0..<count).map { (Double($0) + 0.5) * duration / Double(count) }
    }

    // MARK: Merge

    /// Joins `inputs` into one H.264 MP4 of `width` x `height`; other shapes get black bars and
    /// clips without sound get silence.
    static func merge(inputs: [String], clips: [MergeClip], output: String, width: Int, height: Int, fps: Double) -> [String] {
        let w = VideoKit.even(width), h = VideoKit.even(height)
        let withAudio = clips.contains(where: \.hasAudio)
        var args = inputs.flatMap { ["-i", $0] }
        var graph: [String] = []
        var joined = ""
        for (index, clip) in clips.enumerated() {
            graph.append("[\(index):v:0]scale=\(w):\(h):force_original_aspect_ratio=decrease:force_divisible_by=2,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2:black,setsar=1,fps=\(fmt(fps)),format=yuv420p[v\(index)]")
            joined += "[v\(index)]"
            guard withAudio else { continue }
            if clip.hasAudio {
                graph.append("[\(index):a:0]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a\(index)]")
            } else {
                graph.append("anullsrc=r=48000:cl=stereo,atrim=duration=\(VideoKit.seconds(clip.duration))[a\(index)]")
            }
            joined += "[a\(index)]"
        }
        graph.append("\(joined)concat=n=\(clips.count):v=1:a=\(withAudio ? 1 : 0)[v]\(withAudio ? "[a]" : "")")
        args += ["-filter_complex", graph.joined(separator: ";"), "-map", "[v]"]
        if withAudio { args += ["-map", "[a]", "-c:a", "aac", "-b:a", "192k"] }
        return args + videoEncoder(.h264, .high) + faststart(ext: "mp4") + [output]
    }

    // MARK: Subtitles

    /// Overlays a caption track (an ffconcat list of transparent images, see `SubtitleTimeline`) at
    /// vertical offset `y`.
    static func burnSubtitles(input: String, captionList: String, output: String, ext: String, y: Int, sourceAudio: String?) -> [String] {
        ["-i", input, "-f", "concat", "-safe", "0", "-i", captionList,
         "-filter_complex", "[0:v:0][1:v:0]overlay=0:\(y):format=auto:eof_action=pass,scale=trunc(iw/2)*2:trunc(ih/2)*2[v]",
         "-map", "[v]", "-map", "0:a:0?", "-sn", "-dn"]
            + videoEncoder(.h264, .high) + passthroughAudio(sourceCodec: sourceAudio, ext: ext) + faststart(ext: ext) + [output]
    }
}
