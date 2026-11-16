import Foundation
import Testing
@testable import DevTools

struct HashTests {
    private let abc = Data("abc".utf8)

    @Test func knownDigestsForAbc() {
        let d = HashLogic.hashes(of: abc)
        #expect(d[.md5] == "900150983cd24fb0d6963f7d28e17f72")
        #expect(d[.sha1] == "a9993e364706816aba3e25717850c26c9cd0d89d")
        #expect(d[.sha256] == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(d[.sha384]?.hasPrefix("cb00753f45a35e8bb5a03d699ac65007") == true)
        #expect(d[.sha512]?.hasPrefix("ddaf35a193617abacc417349ae204131") == true)
    }
    @Test func emptyInputDigests() {
        let d = HashLogic.hashes(of: Data())
        #expect(d[.md5] == "d41d8cd98f00b204e9800998ecf8427e")
        #expect(d[.sha256] == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }
    @Test func digestLengthsMatchAlgorithm() {
        let d = HashLogic.hashes(of: abc)
        for algorithm in HashAlgorithm.allCases { #expect(d[algorithm]?.count == algorithm.hexLength) }
    }
    @Test func chunkedUpdatesMatchOneShot() {
        let data = Data((0..<10_000).map { UInt8($0 % 251) })
        var hasher = MultiHasher()
        hasher.update(data.prefix(1))
        hasher.update(data.dropFirst(1).prefix(4_000))
        hasher.update(data.dropFirst(4_001))
        #expect(hasher.finalize() == HashLogic.hashes(of: data))
    }
    @Test func streamsFileLargerThanOneChunk() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-test-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data((0..<(HashLogic.chunkSize * 2 + 12_345)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: url)
        let lastProgress = LockedBox(0.0)
        let streamed = try await HashLogic.hashFile(url) { lastProgress.value = $0 }
        #expect(streamed == HashLogic.hashes(of: data))
        #expect(lastProgress.value > 0.9)
    }
    @Test func emptyFileHashes() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data().write(to: url)
        let digests = try await HashLogic.hashFile(url)
        #expect(digests[.md5] == "d41d8cd98f00b204e9800998ecf8427e")
    }
    @Test func missingFileThrows() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        await #expect(throws: (any Error).self) { _ = try await HashLogic.hashFile(url) }
    }
    @Test func cancelledHashThrows() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-cancel-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 1, count: 1_000).write(to: url)
        let task = Task { try await HashLogic.hashFile(url) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    // MARK: comparing

    private let md5 = "900150983cd24fb0d6963f7d28e17f72"

    @Test func normalizeAcceptsPlainUpperAndPrefixed() {
        #expect(HashLogic.normalizeExpected(md5) == md5)
        #expect(HashLogic.normalizeExpected(md5.uppercased()) == md5)
        #expect(HashLogic.normalizeExpected("md5: \(md5)") == md5)
        #expect(HashLogic.normalizeExpected("sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")?.count == 64)
    }
    @Test func normalizeAcceptsShasumAndBSDOutput() {
        #expect(HashLogic.normalizeExpected("\(md5)  file.txt") == md5)
        #expect(HashLogic.normalizeExpected("MD5 (file.txt) = \(md5)") == md5)
    }
    @Test func normalizeAcceptsSplitHex() {
        let spaced = stride(from: 0, to: 32, by: 2).map { String(md5.dropFirst($0).prefix(2)) }
        #expect(HashLogic.normalizeExpected(spaced.joined(separator: " ")) == md5)
        #expect(HashLogic.normalizeExpected(spaced.joined(separator: ":")) == md5)
    }
    @Test func normalizeRejectsWrongLengthAndNonHex() {
        #expect(HashLogic.normalizeExpected("abc") == nil)
        #expect(HashLogic.normalizeExpected(String(repeating: "g", count: 32)) == nil)
    }
    @Test func compareOutcomes() {
        let d = HashLogic.hashes(of: abc)
        #expect(HashLogic.compare(expected: "  ", with: d) == .empty)
        #expect(HashLogic.compare(expected: "hello", with: d) == .unreadable)
        #expect(HashLogic.compare(expected: md5.uppercased(), with: d) == .match(.md5))
        #expect(HashLogic.compare(expected: String(repeating: "0", count: 64), with: d) == .noMatch)
    }
    @Test func reportListsAlgorithmsInOrder() {
        let report = HashLogic.report(HashLogic.hashes(of: abc), uppercase: true)
        let lines = report.split(separator: "\n")
        #expect(lines.count == 5)
        #expect(lines[0] == "MD5: \(md5.uppercased())")
        #expect(lines[4].hasPrefix("SHA-512: "))
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
