import Foundation
import KitCore

struct SubtitleCue: Equatable {
    var start: Double
    var end: Double
    var text: String
}

struct TimedWord: Equatable {
    var text: String
    var start: Double
    var duration: Double
}

enum Subtitles {
    /// Parses SRT or WebVTT text. Markup tags and cue settings are dropped.
    static func parse(_ source: String) -> [SubtitleCue] {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timingIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0]),
                  end > start else { continue }
            let body = lines[(timingIndex + 1)...].map(stripTags).filter { !$0.isEmpty }.joined(separator: "\n")
            if !body.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: body)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "00:01:02,500", "01:02.500" or "1:02:03.5".
    static func parseTimestamp(_ text: String) -> Double? {
        VideoKit.parseTime(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    static func stripTags(_ line: String) -> String {
        line.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func srtTimestamp(_ seconds: Double) -> String {
        let millis = Int((max(seconds, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", millis / 3_600_000, (millis / 60_000) % 60, (millis / 1000) % 60, millis % 1000)
    }

    static func srt(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(srtTimestamp(cue.start)) --> \(srtTimestamp(cue.end))\n\(cue.text)\n"
        }.joined(separator: "\n")
    }

    /// Groups recognised words into captions: a new caption starts after a pause, or when the
    /// current one would get too long to read.
    static func cues(from words: [TimedWord], maxCharacters: Int = 42, maxDuration: Double = 5, pause: Double = 0.7) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        var current: SubtitleCue?
        for word in words where !word.text.isEmpty {
            let wordEnd = word.start + max(word.duration, 0.05)
            if var cue = current {
                let fits = cue.text.count + 1 + word.text.count <= maxCharacters
                    && wordEnd - cue.start <= maxDuration
                    && word.start - cue.end <= pause
                if fits {
                    cue.text += " " + word.text
                    cue.end = max(cue.end, wordEnd)
                    current = cue
                    continue
                }
                cues.append(cue)
            }
            current = SubtitleCue(start: word.start, end: wordEnd, text: word.text)
        }
        if let current { cues.append(current) }
        // Keep short captions on screen long enough to read, without running into the next one.
        for index in cues.indices {
            let limit = index + 1 < cues.count ? cues[index + 1].start : .infinity
            cues[index].end = min(max(cues[index].end, cues[index].start + 1), max(limit, cues[index].end))
        }
        return cues
    }

    /// The video's sibling subtitle file ("clip.mp4" -> "clip.srt" / "clip.vtt"), if one exists.
    static func sibling(of video: URL) -> URL? {
        let base = video.deletingPathExtension()
        return ["srt", "vtt", "SRT", "VTT"].map { base.appendingPathExtension($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// UTF-8 first, UTF-16 only with a byte-order mark (without one it misreads 8-bit text), then Windows-1252.
    static func decode(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    static func load(_ url: URL) throws -> [SubtitleCue] {
        let data = try Data(contentsOf: url)
        guard let text = decode(data) else {
            throw ToolError("Could not read \(url.lastPathComponent) as text.")
        }
        let cues = parse(text)
        guard !cues.isEmpty else { throw ToolError("No captions found in \(url.lastPathComponent).") }
        return cues
    }
}

/// What the caption track shows over time: `image` is an index into the cue list, nil is nothing.
struct SubtitleTimeline: Equatable {
    struct Entry: Equatable {
        var image: Int?
        var duration: Double
    }
    var entries: [Entry] = []

    /// Cues are assumed sorted; overlaps are resolved by cutting the earlier cue short.
    init(cues: [SubtitleCue]) {
        var cursor = 0.0
        for (index, cue) in cues.enumerated() {
            let start = max(cue.start, cursor)
            let end = index + 1 < cues.count ? min(cue.end, max(cues[index + 1].start, start)) : cue.end
            guard end - start > 0.01 else { continue }
            if start - cursor > 0.001 { entries.append(Entry(image: nil, duration: start - cursor)) }
            entries.append(Entry(image: index, duration: end - start))
            cursor = end
        }
    }

    /// ffconcat list. `imageName` maps a cue index to its file name; `blankName` is the empty image.
    /// The list ends on the blank image because the concat demuxer ignores the last duration.
    func concatList(blankName: String, imageName: (Int) -> String) -> String {
        var lines = ["ffconcat version 1.0"]
        for entry in entries {
            lines.append("file '\(entry.image.map(imageName) ?? blankName)'")
            lines.append("duration \(String(format: "%.3f", entry.duration))")
        }
        lines += ["file '\(blankName)'", "duration 0.040"]
        return lines.joined(separator: "\n") + "\n"
    }
}
