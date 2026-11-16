import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import KitCore

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("kitcore-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func shellCapturesOutputAndStatus() async throws {
    let ok = try await Shell.run("/bin/sh", ["-c", "echo out; echo err 1>&2; exit 3"])
    #expect(ok.status == 3)
    #expect(ok.stdout == "out\n")
    #expect(ok.stderr == "err\n")
}

@Test func shellPipesInputAndStreamsLines() async throws {
    let lines = LockedLines()
    let result = try await Shell.run("/bin/cat", input: Data("a\nb\rc".utf8)) { lines.add($0) }
    #expect(result.stdout == "a\nb\rc")
    #expect(lines.values == ["a", "b", "c"])
}

@Test func shellRunCheckedThrowsOnFailure() async {
    await #expect(throws: ToolError.self) {
        try await Shell.runChecked("/bin/sh", ["-c", "echo nope 1>&2; exit 1"])
    }
}

@Test func shellCancellationTerminatesProcess() async {
    let task = Task { try await Shell.run("/bin/sleep", ["30"]) }
    try? await Task.sleep(for: .milliseconds(200))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func ffmpegParsesProgressLines() {
    #expect(FFmpeg.parseProgress("out_time_us=2500000") == 2.5)
    #expect(FFmpeg.parseProgress("out_time_ms=1000000") == 1)
    #expect(FFmpeg.parseProgress("frame=10") == nil)
}

@Test func ffmpegParsesProbeJSON() throws {
    let json = """
    {"streams":[{"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"avg_frame_rate":"30000/1001",
    "side_data_list":[{"rotation":-90}]},{"codec_type":"audio","codec_name":"aac"}],
    "format":{"duration":"12.5","bit_rate":"800000","size":"1250000","format_name":"mov,mp4"}}
    """
    let info = try FFmpeg.parseProbe(Data(json.utf8))
    #expect(info.duration == 12.5)
    #expect(info.videoCodec == "h264" && info.audioCodec == "aac")
    #expect(abs(info.fps - 29.97) < 0.01)
    #expect(info.displaySize.width == 1080 && info.displaySize.height == 1920)
}

@Test func outputFoldersAndNamesNeverCollide() throws {
    let root = try tempFolder()
    let now = Date()
    let first = try Output.runFolder(for: "Trim: A/B", root: root, now: now)
    let second = try Output.runFolder(for: "Trim: A/B", root: root, now: now)
    #expect(first != second)
    #expect(first.lastPathComponent.hasPrefix("Trim- A-B "))

    let a = Output.uniqueURL(in: first, name: "clip", ext: "mp4")
    try Data().write(to: a)
    let b = Output.uniqueURL(in: first, name: "clip", ext: "mp4")
    #expect(a.lastPathComponent == "clip.mp4" && b.lastPathComponent == "clip 2.mp4")
    #expect(Output.url(for: URL(fileURLWithPath: "/x/photo.heic"), in: first, suffix: "-small", ext: "jpg").lastPathComponent == "photo-small.jpg")
}

@Test func filesExpandFiltersAndRecurses() throws {
    let root = try tempFolder()
    let sub = root.appendingPathComponent("sub")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    for name in ["b.png", "a.jpg", "notes.txt", ".hidden.png"] { try Data().write(to: root.appendingPathComponent(name)) }
    try Data().write(to: sub.appendingPathComponent("c.PNG"))

    let images = Files.expand([root, root.appendingPathComponent("a.jpg")], types: [.image]).map(\.lastPathComponent)
    #expect(images == ["a.jpg", "b.png", "c.PNG"])
    #expect(Files.expand([root], types: []).count == 4)
}

@Test func toolSearchMatchesAllWords() {
    let tool = Tool(id: "video.compress", name: "Compress Video", summary: "Shrink video files", category: .video, symbol: "film", keywords: ["smaller", "mp4"]) { EmptyView() }
    #expect(tool.matches(""))
    #expect(tool.matches("comp vid"))
    #expect(tool.matches("MP4"))
    #expect(!tool.matches("compress pdf"))
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func add(_ line: String) { lock.lock(); storage.append(line); lock.unlock() }
    var values: [String] { lock.lock(); defer { lock.unlock() }; return storage }
}

@Test func shellReturnsEvenWhenGrandchildHoldsPipeOpen() async throws {
    let start = Date()
    let result = try await Shell.run("/bin/sh", ["-c", "echo hi; sleep 5 &"])
    #expect(result.stdout == "hi\n")
    #expect(Date().timeIntervalSince(start) < 3)
}

@Test func shellCancelledBeforeStartThrowsWithoutRunning() async {
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await Shell.run("/bin/sleep", ["30"])
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func shellCancelKillsGrandchildrenViaProcessGroup() async throws {
    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("grand-\(UUID().uuidString)")
    let task = Task { try await Shell.run("/bin/sh", ["-c", "(sleep 2; touch \(marker.path)) & wait"]) }
    try await Task.sleep(for: .milliseconds(300))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    try await Task.sleep(for: .milliseconds(2500))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test func shellSurvivesChildClosingStdinEarly() async throws {
    let big = Data(repeating: 65, count: 4_000_000)
    let result = try await Shell.run("/usr/bin/true", input: big)
    #expect(result.succeeded)
}

@Test func shellReportsLiveProcessWhileRunning() async throws {
    let task = Task { try await Shell.run("/bin/sleep", ["30"]) }
    try await Task.sleep(for: .milliseconds(200))
    #expect(Shell.hasLiveProcesses)
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func uniqueURLNeverRepeatsEvenBeforeWrite() throws {
    let folder = try tempFolder()
    let urls = (0..<20).map { _ in Output.uniqueURL(in: folder, name: "a", ext: "txt") }
    #expect(Set(urls.map(\.path)).count == 20)
    let reserved = Output.reserveURL(in: folder, name: "b", ext: "txt")
    #expect(FileManager.default.fileExists(atPath: reserved.path))
    #expect(Output.uniqueURL(in: folder, name: "b", ext: "txt") != reserved)
}
