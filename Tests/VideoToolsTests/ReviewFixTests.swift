import Testing
import Foundation
@testable import VideoTools
@testable import KitCore

struct ReviewFixTests {
    @Test func subtitlesFallBackToWindows1252() {
        #expect(Subtitles.decode(Data([0x93, 0x41, 0x94])) == "\u{201C}A\u{201D}")
    }

    @Test func frameMapsRealVideoStream() {
        let args = VideoArgs.frame(input: "a.mp4", output: "o.png", time: 1, format: .png, maxShortSide: nil, videoStream: 2)
        #expect(args.contains("-map") && args.contains("0:2"))
        #expect(!VideoArgs.frame(input: "a.mp4", output: "o.png", time: 1, format: .png, maxShortSide: nil).contains("-map"))
    }

    @Test func skipsAttachedPicture() {
        var info = MediaInfo()
        info.rawJSON = Data(#"{"streams":[{"index":0,"codec_type":"video","disposition":{"attached_pic":1}},{"index":1,"codec_type":"video","disposition":{"attached_pic":0}}]}"#.utf8)
        #expect(VideoKit.videoStreamIndex(info) == 1)
    }

    @Test func exactTrimReencodes() {
        let exact = VideoArgs.trim(input: "a", output: "b", start: 1, end: 3, exact: true)
        #expect(exact.contains("libx264"))
        #expect(VideoArgs.trim(input: "a", output: "b", start: 1, end: 3).contains("copy"))
    }
}
