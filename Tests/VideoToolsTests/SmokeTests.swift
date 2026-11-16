import Testing
import Foundation
import CoreGraphics
@testable import VideoTools
@testable import KitCore

/// Runs the real FFmpeg command lines against small generated clips.
@Suite(.enabled(if: FFmpeg.isInstalled))
struct SmokeTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("VideoToolsSmoke-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// 2 s, 320x240 H.264 + AAC (or no audio).
    func clip(_ name: String, audio: Bool = true, size: String = "320x240") async throws -> URL {
        let url = folder.appendingPathComponent(name)
        var args = ["-f", "lavfi", "-i", "testsrc=duration=2:size=\(size):rate=25"]
        if audio { args += ["-f", "lavfi", "-i", "sine=frequency=440:duration=2", "-c:a", "aac", "-shortest"] }
        try await FFmpeg.run(args + ["-c:v", "libx264", "-pix_fmt", "yuv420p", url.path])
        return url
    }

    func out(_ name: String) -> URL { folder.appendingPathComponent(name) }

    @Test func compressConvertSpeedMute() async throws {
        let input = try await clip("in.mp4")
        try await FFmpeg.run(VideoArgs.compress(input: input.path, output: out("c.mp4").path, codec: .hevc, quality: .small, maxShortSide: 120, removeAudio: false, hardware: false))
        let compressed = try await FFmpeg.probe(out("c.mp4"))
        #expect(compressed.videoCodec == "hevc" && compressed.height == 120 && compressed.hasAudio)

        try await FFmpeg.run(VideoArgs.convert(input: input.path, output: out("v.mov").path, ext: "mov", codec: .h264, quality: .high, copyWhenPossible: true, sourceVideo: "h264", sourceAudio: "aac"))
        try await FFmpeg.run(VideoArgs.convert(input: input.path, output: out("v.webm").path, ext: "webm", codec: .h264, quality: .small, copyWhenPossible: true, sourceVideo: "h264", sourceAudio: "aac"))
        let webm = try await FFmpeg.probe(out("v.webm"))
        #expect(webm.videoCodec == "vp9" && webm.audioCodec == "opus")

        try await FFmpeg.run(VideoArgs.speed(input: input.path, output: out("s.mp4").path, ext: "mp4", speed: 2, keepPitch: true, mute: false, sampleRate: 44100))
        let fast = try await FFmpeg.probe(out("s.mp4"))
        #expect(abs(fast.duration - 1) < 0.2)

        try await FFmpeg.run(VideoArgs.mute(input: input.path, output: out("m.mp4").path))
        #expect(try await !FFmpeg.probe(out("m.mp4")).hasAudio)
    }

    @Test func trimGifResizeCrop() async throws {
        let input = try await clip("in.mp4")
        try await FFmpeg.run(VideoArgs.trim(input: input.path, output: out("t.mp4").path, start: 0.5, end: 1.5))
        // Stream copy starts at the keyframe at or before the start, so the clip can run a little long.
        let trimmed = try await FFmpeg.probe(out("t.mp4")).duration
        #expect(trimmed >= 0.9 && trimmed < 1.8)

        try await FFmpeg.run(VideoArgs.gif(input: input.path, output: out("g.gif").path, fps: 10, width: 160, loopForever: true, range: (0.5, 1)))
        let gif = try await FFmpeg.probe(out("g.gif"))
        #expect(gif.videoCodec == "gif" && gif.width == 160)

        try await FFmpeg.run(VideoArgs.resize(input: input.path, output: out("r.mp4").path, ext: "mp4", width: 200, height: 200, mode: .bars, sourceAudio: "aac"))
        let resized = try await FFmpeg.probe(out("r.mp4"))
        #expect(resized.width == 200 && resized.height == 200)

        let turned = Orientation().rotated(clockwise: true)
        try await FFmpeg.run(VideoArgs.cropRotate(input: input.path, output: out("cr.mp4").path, ext: "mp4", orientation: turned,
                                                  crop: CGRect(x: 0, y: 0, width: 1, height: 0.5), orientedWidth: 240, orientedHeight: 320, sourceAudio: "aac"))
        let cropped = try await FFmpeg.probe(out("cr.mp4"))
        #expect(cropped.width == 240 && cropped.height == 160)
    }

    @Test func framesAllModesAndHEIC() async throws {
        let input = try await clip("in.mp4", audio: false)
        let interval = try await FrameExtractor.extract(input: input, folder: folder, mode: .interval, interval: 0.5, count: 0, time: 0, format: .jpeg, maxShortSide: nil) { _ in }
        #expect(interval.count >= 3)
        let heicInterval = try await FrameExtractor.extract(input: input, folder: folder, mode: .interval, interval: 1, count: 0, time: 0, format: .heic, maxShortSide: nil) { _ in }
        #expect(heicInterval.count >= 2 && heicInterval.allSatisfy { $0.path.hasPrefix(folder.path) && $0.pathExtension == "heic" && Files.size($0) > 0 })
        let even = try await FrameExtractor.extract(input: input, folder: folder, mode: .evenly, interval: 0, count: 3, time: 0, format: .heic, maxShortSide: 120) { _ in }
        #expect(even.count == 3 && even.allSatisfy { $0.pathExtension == "heic" && Files.size($0) > 0 })
        let single = try await FrameExtractor.extract(input: input, folder: folder, mode: .single, interval: 0, count: 0, time: 1, format: .png, maxShortSide: nil) { _ in }
        #expect(single.count == 1 && FileManager.default.fileExists(atPath: single[0].path))
        await #expect(throws: ToolError.self) {
            _ = try await FrameExtractor.extract(input: input, folder: self.folder, mode: .single, interval: 0, count: 0, time: 30, format: .png, maxShortSide: nil) { _ in }
        }
    }

    @Test func mergeAndReplaceAudio() async throws {
        let a = try await clip("a.mp4")
        let b = try await clip("b.mp4", audio: false, size: "240x320")
        try await FFmpeg.run(VideoArgs.merge(inputs: [a.path, b.path], clips: [MergeClip(hasAudio: true, duration: 2), MergeClip(hasAudio: false, duration: 2)],
                                             output: out("merged.mp4").path, width: 320, height: 240, fps: 25))
        let merged = try await FFmpeg.probe(out("merged.mp4"))
        #expect(abs(merged.duration - 4) < 0.3 && merged.hasAudio && merged.width == 320)

        let music = out("music.m4a")
        try await FFmpeg.run(["-f", "lavfi", "-i", "sine=frequency=880:duration=0.7", "-c:a", "aac", music.path])
        try await FFmpeg.run(VideoArgs.replaceAudio(video: a.path, audio: music.path, output: out("ra.mp4").path, ext: "mp4", videoDuration: 2,
                                                    loop: true, originalVolume: 0.5, videoHasAudio: true))
        let replaced = try await FFmpeg.probe(out("ra.mp4"))
        #expect(replaced.hasAudio && abs(replaced.duration - 2) < 0.2)
    }

    @Test func burnSubtitlesAndMediaReport() async throws {
        let input = try await clip("in.mp4")
        let cues = [SubtitleCue(start: 0.2, end: 1, text: "Hello"), SubtitleCue(start: 1.2, end: 1.8, text: "Two\nlines")]
        let work = folder.appendingPathComponent("caps")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let style = CaptionStyle(size: .large, position: .bottom, look: .box)
        let track = try CaptionRenderer.writeTrack(cues: cues, width: 320, height: 240, style: style, into: work)
        let y = CaptionRenderer.overlayY(height: 240, stripHeight: track.stripHeight, position: .bottom)
        try await FFmpeg.run(VideoArgs.burnSubtitles(input: input.path, captionList: track.list.path, output: out("sub.mp4").path, ext: "mp4", y: y, sourceAudio: "aac"))
        let burned = try await FFmpeg.probe(out("sub.mp4"))
        #expect(burned.width == 320 && abs(burned.duration - 2) < 0.2 && burned.hasAudio)

        let info = try await FFmpeg.probe(input)
        let report = try MediaReport(fileName: "in.mp4", sizeBytes: Files.size(input), json: info.rawJSON)
        #expect(report.text.contains("320 × 240") && report.text.contains("H264"))
    }

    @Test func speechAudioExtractionCommand() async throws {
        let input = try await clip("in.mp4")
        let wav = out("speech.wav")
        try await FFmpeg.run(["-i", input.path, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", wav.path])
        #expect(Files.size(wav) > 10_000)
    }

    @Test func ytdlpRunsWhenInstalled() async throws {
        guard let ytdlp = Shell.which("yt-dlp") else { return }
        let result = try await Shell.run(ytdlp, ["--version"])
        #expect(result.succeeded && !result.stdout.isEmpty)
    }
}
