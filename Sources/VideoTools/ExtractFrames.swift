import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import KitCore

enum FrameMode: String, CaseIterable, Identifiable {
    case interval, evenly, single
    var id: String { rawValue }
    var title: String {
        switch self {
        case .interval: "Every N seconds"
        case .evenly: "Evenly spaced"
        case .single: "Single frame"
        }
    }
}

enum FrameExtractor {
    /// Converts a PNG to HEIC next to `destination`'s folder. The PNG is a temporary file of ours.
    static func writeHEIC(from png: URL, to destination: URL) throws {
        guard let source = CGImageSourceCreateWithURL(png as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ToolError("Could not read the extracted frame.")
        }
        guard let target = CGImageDestinationCreateWithURL(destination as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw ToolError("HEIC is not supported on this Mac.")
        }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ToolError("Could not write \(destination.lastPathComponent).") }
    }

    /// Runs the extraction for one video and returns the images written into `folder`.
    static func extract(
        input: URL, folder: URL, mode: FrameMode, interval: Double, count: Int, time: Double,
        format: FrameFormat, maxShortSide: Int?, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        let info = try await VideoKit.probeVideo(input)
        let stream = VideoKit.videoStreamIndex(info)
        let base = input.deletingPathExtension().lastPathComponent
        // HEIC goes through PNG first; FFmpeg's HEIC output is not reliable everywhere.
        let ffmpegFormat: FrameFormat = format == .heic ? .png : format
        let work = format == .heic ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : folder
        if format == .heic { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true) }
        defer { if format == .heic { try? FileManager.default.removeItem(at: work) } }

        var written: [URL] = []
        switch mode {
        case .single:
            guard time < info.duration || info.duration == 0 else {
                throw ToolError("The time is past the end of this video (\(VideoKit.formatTime(info.duration))).")
            }
            let out = Output.url(for: input, in: work, suffix: " \(VideoKit.formatTime(time).replacingOccurrences(of: ":", with: "."))", ext: ffmpegFormat.ext)
            try await FFmpeg.run(VideoArgs.frame(input: input.path, output: out.path, time: time, format: ffmpegFormat, maxShortSide: maxShortSide, videoStream: stream))
            // ffmpeg exits cleanly without writing anything when the seek lands past the last frame.
            guard FileManager.default.fileExists(atPath: out.path) else { throw ToolError("No frame at this time.") }
            written = [out]
        case .evenly:
            let times = VideoArgs.evenlySpacedTimes(duration: info.duration, count: count)
            guard !times.isEmpty else { throw ToolError("Could not read the length of this video.") }
            for (index, at) in times.enumerated() {
                try Task.checkCancellation()
                let out = Output.uniqueURL(in: work, name: "\(base) \(String(format: "%03d", index + 1))", ext: ffmpegFormat.ext)
                try await FFmpeg.run(VideoArgs.frame(input: input.path, output: out.path, time: at, format: ffmpegFormat, maxShortSide: maxShortSide, videoStream: stream))
                // A time with no frame (right at the end) is skipped; if none exist, the check below reports it.
                if FileManager.default.fileExists(atPath: out.path) { written.append(out) }
                progress(Double(index + 1) / Double(times.count))
            }
        case .interval:
            let sub = Output.uniqueURL(in: work, name: "\(base) frames", ext: "")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let pattern = sub.appendingPathComponent("\(base) %04d.\(ffmpegFormat.ext)").path
            try await FFmpeg.run(VideoArgs.framesEvery(input: input.path, pattern: pattern, interval: interval, format: ffmpegFormat, maxShortSide: maxShortSide, videoStream: stream),
                                 duration: info.duration, progress: progress)
            written = try FileManager.default.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == ffmpegFormat.ext }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        guard !written.isEmpty else { throw ToolError(mode == .single ? "No frame at this time." : "No frames were extracted.") }
        guard format == .heic else { return written }

        // Mirror the PNG layout in the real output folder as HEIC.
        var results: [URL] = []
        for png in written {
            try Task.checkCancellation()
            let relative = png.resolvingSymlinksInPath().path.dropFirst(work.resolvingSymlinksInPath().path.count + 1)
            let target = folder.appendingPathComponent(String(relative)).deletingPathExtension().appendingPathExtension("heic")
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeHEIC(from: png, to: target)
            results.append(target)
        }
        return results
    }
}

struct ExtractFramesView: View {
    @State private var mode = FrameMode.interval
    @State private var interval = 1.0
    @State private var count = 10
    @State private var timeText = "0"
    @State private var format = FrameFormat.png
    @State private var maxSide = 0

    private var isValid: Bool {
        switch mode {
        case .interval: interval >= 0.04 && interval <= 3600
        case .evenly: (1...500).contains(count)
        case .single: VideoKit.parseTime(timeText) != nil
        }
    }

    var body: some View {
        FFmpegGate {
            BatchToolView(toolName: "Extract Frames", accepts: VideoKit.videoTypes, actionTitle: "Extract Frames",
                          dropPrompt: "Drop videos or a folder", canRun: isValid) {
                OptionsPanel {
                    OptionRow("Frames") {
                        Picker("Frames", selection: $mode) {
                            ForEach(FrameMode.allCases) { Text($0.title).tag($0) }
                        }.fixedSize()
                    }
                    switch mode {
                    case .interval:
                        OptionRow("Every (seconds)") { TextField("1", value: $interval, format: .number).frame(width: 70).multilineTextAlignment(.trailing) }
                    case .evenly:
                        OptionRow("Number of frames") { TextField("10", value: $count, format: .number).frame(width: 70).multilineTextAlignment(.trailing) }
                    case .single:
                        OptionRow("At time") { TextField("0:00", text: $timeText).frame(width: 80).multilineTextAlignment(.trailing) }
                    }
                    OptionRow("Format") {
                        Picker("Format", selection: $format) {
                            ForEach(FrameFormat.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).fixedSize()
                    }
                    OptionRow("Size") {
                        Picker("Size", selection: $maxSide) {
                            Text("Original").tag(0)
                            Text("1080p").tag(1080)
                            Text("720p").tag(720)
                        }.fixedSize()
                    }
                    if !isValid { OptionNote(validationNote) }
                    OptionNote("PNG keeps every detail, JPEG is small and opens anywhere, HEIC is small with good quality on Apple devices.")
                }
            } process: { job in
                try await FrameExtractor.extract(
                    input: job.input, folder: job.outputFolder, mode: mode, interval: interval, count: count,
                    time: VideoKit.parseTime(timeText) ?? 0, format: format,
                    maxShortSide: maxSide == 0 ? nil : maxSide, progress: job.progress
                )
            }
        }
    }

    private var validationNote: String {
        switch mode {
        case .interval: "Enter an interval from 0.04 to 3600 seconds."
        case .evenly: "Enter from 1 to 500 frames."
        case .single: "Enter a time like 12.5 or 1:23."
        }
    }
}
