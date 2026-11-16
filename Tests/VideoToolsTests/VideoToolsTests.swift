import Testing
import Foundation
import CoreGraphics
@testable import VideoTools
@testable import KitCore

@Test func registryHasFifteenToolsInOrder() async {
    let ids = await MainActor.run { VideoTools.all.map(\.id) }
    #expect(ids == [
        "video.download", "video.subtitles", "video.speed", "video.frames", "video.record", "video.compress",
        "video.convert", "video.resize", "video.crop", "video.info", "video.trim", "video.merge", "video.mute",
        "video.replaceaudio", "video.gif",
    ])
    let categories = await MainActor.run { Set(VideoTools.all.map(\.category)) }
    #expect(categories == [.video])
}

// MARK: Time and sizes

@Test func parsesAndFormatsTimes() {
    #expect(VideoKit.parseTime("12.5") == 12.5)
    #expect(VideoKit.parseTime("1:23") == 83)
    #expect(VideoKit.parseTime("1:02:03.5") == 3723.5)
    #expect(VideoKit.parseTime("abc") == nil)
    #expect(VideoKit.parseTime("-1") == nil)
    #expect(VideoKit.parseTime("1:2:3:4") == nil)
    #expect(VideoKit.formatTime(65.3) == "1:05.3")
    #expect(VideoKit.formatTime(3723) == "1:02:03.0")
    #expect(VideoKit.even(7) == 6)
    #expect(VideoKit.even(1) == 2)
}

@Test func containerChoiceKeepsKnownFormats() {
    #expect(ContainerChoice.same.ext(forInput: "MOV") == "mov")
    #expect(ContainerChoice.same.ext(forInput: "avi") == "mp4")
    #expect(ContainerChoice.mov.ext(forInput: "mp4") == "mov")
}

// MARK: FFmpeg argument builders

@Test func compressArgs() {
    let args = VideoArgs.compress(input: "in.mov", output: "out.mp4", codec: .hevc, quality: .small, maxShortSide: 720, removeAudio: true, hardware: false)
    #expect(args.first == "-i" && args.last == "out.mp4")
    #expect(args.contains("libx265") && args.contains("hvc1") && args.contains("-an"))
    #expect(args.contains("31"))
    #expect(args.contains { $0.contains("min(720") })
    let hw = VideoArgs.compress(input: "a", output: "b", codec: .h264, quality: .high, maxShortSide: nil, removeAudio: false, hardware: true)
    #expect(hw.contains("h264_videotoolbox") && !hw.contains("-vf") && hw.contains("192k"))
}

@Test func convertCopiesWhenCodecsFit() {
    let copy = VideoArgs.convert(input: "a.mov", output: "b.mp4", ext: "mp4", codec: .h264, quality: .high, copyWhenPossible: true, sourceVideo: "h264", sourceAudio: "aac")
    #expect(copy.contains("copy") && !copy.contains("libx264"))
    let webm = VideoArgs.convert(input: "a.mov", output: "b.webm", ext: "webm", codec: .h264, quality: .high, copyWhenPossible: true, sourceVideo: "h264", sourceAudio: "aac")
    #expect(webm.contains("libvpx-vp9") && webm.contains("libopus") && !webm.contains("+faststart"))
    let silent = VideoArgs.convert(input: "a", output: "b.mov", ext: "mov", codec: .h264, quality: .balanced, copyWhenPossible: false, sourceVideo: "h264", sourceAudio: nil)
    #expect(silent.contains("libx264") && silent.contains("-an"))
}

@Test func atempoChainStaysInRange() {
    #expect(VideoArgs.atempoChain(2) == [2])
    #expect(VideoArgs.atempoChain(4) == [2, 2])
    #expect(VideoArgs.atempoChain(0.25) == [0.5, 0.5])
    #expect(abs(VideoArgs.atempoChain(3).reduce(1, *) - 3) < 0.0001)
    #expect(VideoArgs.atempoChain(3).allSatisfy { (0.5...2).contains($0) })
}

@Test func speedArgs() {
    let pitch = VideoArgs.speed(input: "a", output: "b.mp4", ext: "mp4", speed: 2, keepPitch: true, mute: false, sampleRate: 48000)
    #expect(pitch.contains("setpts=PTS/2") && pitch.contains("atempo=2"))
    let chipmunk = VideoArgs.speed(input: "a", output: "b.mp4", ext: "mp4", speed: 1.5, keepPitch: false, mute: false, sampleRate: 44100)
    #expect(chipmunk.contains("asetrate=66150,aresample=44100"))
    let muted = VideoArgs.speed(input: "a", output: "b.mp4", ext: "mp4", speed: 0.5, keepPitch: true, mute: true, sampleRate: 48000)
    #expect(muted.contains("-an") && !muted.contains("-filter:a"))
}

@Test func trimMuteAndGifArgs() {
    let trim = VideoArgs.trim(input: "a", output: "b", start: 1, end: 3.5)
    #expect(Array(trim.prefix(2)) == ["-ss", "1.000"] && trim.contains("2.500") && trim.contains("copy"))
    #expect(VideoArgs.mute(input: "a", output: "b").contains("-an"))
    let gif = VideoArgs.gif(input: "a", output: "b.gif", fps: 10, width: 320, loopForever: false, range: (2, 3))
    #expect(gif.contains("-1") && gif.contains { $0.contains("palettegen") && $0.contains("min(320,iw)") })
}

@Test func replaceAudioMixesOrReplaces() {
    let mix = VideoArgs.replaceAudio(video: "v", audio: "a", output: "o.mp4", ext: "mp4", videoDuration: 10, loop: true, originalVolume: 0.3, videoHasAudio: true)
    #expect(mix.contains("-stream_loop") && mix.contains { $0.contains("amix") && $0.contains("volume=0.3") })
    let replace = VideoArgs.replaceAudio(video: "v", audio: "a", output: "o.mp4", ext: "mp4", videoDuration: 10, loop: false, originalVolume: 0, videoHasAudio: true)
    #expect(!replace.contains("-stream_loop") && replace.contains { $0.contains("apad") } && !replace.contains { $0.contains("amix") })
    #expect(ReplaceAudioView.outputExt(forInput: "AVI") == "mkv")
}

@Test func resizeFilters() {
    #expect(VideoArgs.resizeFilter(width: 1281, height: 720, mode: .stretch) == "scale=1280:720,setsar=1")
    #expect(VideoArgs.resizeFilter(width: 1080, height: 1920, mode: .bars).contains("pad=1080:1920"))
    #expect(VideoArgs.resizeFilter(width: 1080, height: 1080, mode: .fill).contains("crop=1080:1080"))
}

@Test func orientationAndCrop() {
    let right = Orientation().rotated(clockwise: true)
    #expect(right.filters == ["transpose=1"] && right.swapsSides)
    #expect(right.rotated(clockwise: false).isIdentity)
    var mirrored = Orientation()
    mirrored.flipH = true
    #expect(mirrored.rotated(clockwise: true).flipV)
    let box = VideoArgs.pixelCrop(CGRect(x: 0.5, y: 0.5, width: 0.6, height: 0.6), width: 1920, height: 1080)
    #expect(box.w % 2 == 0 && box.h % 2 == 0 && box.x + box.w <= 1920 && box.y + box.h <= 1080)
    let full = VideoArgs.cropRotate(input: "a", output: "b.mp4", ext: "mp4", orientation: Orientation(), crop: CropMath.full, orientedWidth: 100, orientedHeight: 100, sourceAudio: nil)
    #expect(!full.contains { $0.contains("crop=") })
}

@Test func evenlySpacedFrameTimes() {
    #expect(VideoArgs.evenlySpacedTimes(duration: 10, count: 2) == [2.5, 7.5])
    #expect(VideoArgs.evenlySpacedTimes(duration: 0, count: 3).isEmpty)
}

@Test func mergeArgsFillSilenceForClipsWithoutSound() {
    let args = VideoArgs.merge(inputs: ["a", "b"], clips: [MergeClip(hasAudio: true, duration: 2), MergeClip(hasAudio: false, duration: 3)], output: "o.mp4", width: 1280, height: 720, fps: 30)
    let graph = args[args.firstIndex(of: "-filter_complex")! + 1]
    #expect(graph.contains("anullsrc") && graph.contains("atrim=duration=3.000") && graph.contains("concat=n=2:v=1:a=1"))
    #expect(MergeVideosView.targetSize(firstWidth: 1080, firstHeight: 1920, shortSide: 720) == (720, 1280))
    #expect(MergeVideosView.targetSize(firstWidth: 641, firstHeight: 480, shortSide: 0) == (640, 480))
}

// MARK: Subtitles

@Test func parsesSRTAndVTT() {
    let srt = "1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Hello</i>\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nWorld\r\nagain\r\n"
    let cues = Subtitles.parse(srt)
    #expect(cues == [SubtitleCue(start: 1, end: 2.5, text: "Hello"), SubtitleCue(start: 3, end: 4, text: "World\nagain")])
    let vtt = "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\nHi\n"
    #expect(Subtitles.parse(vtt) == [SubtitleCue(start: 1, end: 2, text: "Hi")])
    #expect(Subtitles.srtTimestamp(3723.5) == "01:02:03,500")
    #expect(Subtitles.parse(Subtitles.srt(cues)) == cues)
}

@Test func groupsWordsIntoCues() {
    let words = [TimedWord(text: "Hello", start: 0, duration: 0.4), TimedWord(text: "there.", start: 0.5, duration: 0.4),
                 TimedWord(text: "Next", start: 3, duration: 0.3)]
    let cues = Subtitles.cues(from: words)
    #expect(cues.count == 2 && cues[0].text == "Hello there." && cues[1].start == 3)
    #expect(cues[1].end >= 4)
}

@Test func timelineFillsGapsAndCutsOverlaps() {
    let timeline = SubtitleTimeline(cues: [SubtitleCue(start: 1, end: 3, text: "a"), SubtitleCue(start: 2, end: 4, text: "b")])
    #expect(timeline.entries == [.init(image: nil, duration: 1), .init(image: 0, duration: 1), .init(image: 1, duration: 2)])
    let list = timeline.concatList(blankName: "blank.png") { "cue\($0).png" }
    #expect(list.hasPrefix("ffconcat version 1.0") && list.hasSuffix("file 'blank.png'\nduration 0.040\n"))
}

// MARK: Download

@Test func findsLinksInPastedText() {
    let links = DownloadArgs.links(in: "watch https://youtu.be/abc, and\nhttps://youtu.be/abc ftp://x.y <https://vimeo.com/1>")
    #expect(links.map(\.absoluteString) == ["https://youtu.be/abc", "https://vimeo.com/1"])
}

@Test func downloadArguments() {
    #expect(DownloadArgs.formatSelector(.p720, preferH264: false) == "bv*[height<=720]+ba/b[height<=720]")
    #expect(DownloadArgs.formatSelector(.best, preferH264: true).hasPrefix("bv*[vcodec^=avc1]+ba[ext=m4a]"))
    let audio = DownloadArgs.arguments(url: URL(string: "https://x.com/v")!, folder: URL(fileURLWithPath: "/tmp/f"), format: .audio, preferH264: true, ffmpegFolder: "/opt/homebrew/bin")
    #expect(audio.contains("-x") && audio.contains("m4a") && Array(audio.suffix(2)) == ["--", "https://x.com/v"])
    #expect(abs((DownloadArgs.parseProgress("[download]  42.7% of 10.00MiB at 1MiB/s") ?? 0) - 0.427) < 0.0001)
    #expect(DownloadArgs.parseProgress("[info] 50% done") == nil)
    #expect(DownloadArgs.errorMessage("WARNING: x\nERROR: [youtube] abc: Video unavailable") == "[youtube] abc: Video unavailable")
}

// MARK: Media info, crop, trim, recording

@Test func mediaReportReadsTracksAndLocation() throws {
    let json = """
    {"format":{"duration":"12.5","size":"2048000","bit_rate":"1310720","format_long_name":"QuickTime / MOV",
      "tags":{"com.apple.quicktime.make":"Apple","com.apple.quicktime.model":"iPhone 15",
              "com.apple.quicktime.location.ISO6709":"+37.7858-122.4064+010.000/","creation_time":"2026-01-02T03:04:05Z"}},
     "streams":[{"codec_type":"video","codec_name":"hevc","width":1920,"height":1080,"avg_frame_rate":"30000/1001","pix_fmt":"yuv420p"},
                {"codec_type":"audio","codec_name":"aac","sample_rate":"48000","channels":2,"channel_layout":"stereo"}]}
    """
    let report = try MediaReport(fileName: "clip.mov", sizeBytes: 0, json: Data(json.utf8))
    #expect(report.sections.map(\.title) == ["Summary", "Video track 1", "Audio track 1", "Recording"])
    #expect(report.location?.latitude == 37.7858 && report.location?.longitude == -122.4064)
    #expect(report.text.contains("Device: Apple iPhone 15") && report.text.contains("29.97 fps") && report.text.contains("48 kHz"))
    #expect(MediaReport.parseISO6709("garbage") == nil)
    #expect(MediaReport.bitrate(1_500_000) == "1.5 Mb/s")
}

@Test func cropMathKeepsAspectAndBounds() {
    let wide = CropMath.fitted(.square, pictureAspect: 16.0 / 9)
    #expect(abs(wide.width * 16 / 9 - wide.height) < 0.0001 && wide.height == 1)
    let moved = CropMath.moved(CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4), by: CGSize(width: 1, height: -1))
    #expect(abs(moved.minX - 0.6) < 0.0001 && moved.minY == 0 && moved.width == 0.4)
    let resized = CropMath.resized(CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), corner: .bottomRight, to: CGPoint(x: 2, y: 0.5), aspect: .free, pictureAspect: 1)
    #expect(abs(resized.maxX - 1) < 0.0001 && abs(resized.maxY - 0.5) < 0.0001 && resized.minX == 0.2)
    let locked = CropMath.resized(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), corner: .bottomRight, to: CGPoint(x: 0.9, y: 0.3), aspect: .wide, pictureAspect: 16.0 / 9)
    #expect(abs(locked.width - locked.height) < 0.0001 && locked.maxX <= 1 && locked.maxY <= 1)
    let tiny = CropMath.resized(CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), corner: .topLeft, to: CGPoint(x: 0.9, y: 0.9), aspect: .free, pictureAspect: 1)
    #expect(tiny.width >= CropMath.minimumSide && tiny.maxX <= 0.7 + 0.0001)
}

@Test func trimRangeClamps() {
    #expect(TrimMath.clamp(start: -1, end: 20, duration: 10, movingStart: true) == (0, 10))
    let collided = TrimMath.clamp(start: 5, end: 5, duration: 10, movingStart: true)
    #expect(abs(collided.end - collided.start - TrimMath.minimumLength) < 0.0001 && collided.end == 5)
    let atEnd = TrimMath.clamp(start: 10, end: 10, duration: 10, movingStart: false)
    #expect(atEnd.end == 10 && atEnd.start < 10)
}

@Test func recordingSizeCapsShortSideWithoutEnlarging() {
    #expect(RecordingSize.output(width: 3024, height: 1964, cap: 1080) == (1662, 1080))
    #expect(RecordingSize.output(width: 1280, height: 720, cap: 1440) == (1280, 720))
    #expect(RecordingSize.output(width: 1081, height: 1921, cap: nil) == (1080, 1920))
    #expect(RecordingSize.fileName(at: Date(timeIntervalSince1970: 0)).hasPrefix("Screen Recording "))
}
