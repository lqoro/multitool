import Testing
import Foundation
@testable import FileTools

@Suite struct DuplicatesTests {
    private func scan(_ dir: URL, _ options: ScanOptions = ScanOptions()) throws -> [DuplicateGroup] {
        try Duplicates.scan(roots: [dir], options: options)
    }

    @Test func groupsIdenticalFilesOnly() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("same content", to: "a.txt", in: dir)
        try write("same content", to: "sub/b.dat", in: dir)
        try write("same content", to: "sub/deep/c", in: dir)
        try write("same length!", to: "d.txt", in: dir)       // same size, different bytes
        try write("unique", to: "e.txt", in: dir)
        let groups = try scan(dir)
        #expect(groups.count == 1)
        #expect(groups[0].files.map { $0.url.lastPathComponent }.sorted() == ["a.txt", "b.dat", "c"])
        #expect(groups[0].reclaimable == 24)
    }

    @Test func differencesInTheMiddleOfBigFilesAreCaught() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let one = Data(repeating: 7, count: 300_000)
        var two = one
        two[150_000] = 9
        try one.write(to: dir.appendingPathComponent("one"))
        try two.write(to: dir.appendingPathComponent("two"))
        try one.write(to: dir.appendingPathComponent("three"))
        let groups = try scan(dir)
        #expect(groups.count == 1)
        #expect(groups[0].files.map { $0.url.lastPathComponent }.sorted() == ["one", "three"])
    }

    @Test func emptyFilesAndSmallFilesAreSkipped() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("", to: "a", in: dir); try write("", to: "b", in: dir)
        try write("tiny", to: "c", in: dir); try write("tiny", to: "d", in: dir)
        #expect(try scan(dir).count == 1)
        #expect(try scan(dir, ScanOptions(minimumSize: 100)).isEmpty)
    }

    @Test func hiddenFilesAndPackagesFollowOptions() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("xx", to: "a.txt", in: dir)
        try write("xx", to: ".hidden.txt", in: dir)
        #expect(try scan(dir).isEmpty)
        #expect(try scan(dir, ScanOptions(includeHidden: true)).count == 1)
        try write("pp", to: "p1.txt", in: dir)
        try write("pp", to: "Thing.photoslibrary/p2.txt", in: dir)
        #expect(try scan(dir, ScanOptions(includePackages: true)).allSatisfy { !$0.files.contains { $0.url.path.contains("photoslibrary") } })
    }

    @Test func hardLinksAndSymlinksAreNotDuplicates() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("content", to: "a.txt", in: dir)
        try FileManager.default.linkItem(at: a, to: dir.appendingPathComponent("hard.txt"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("soft.txt"), withDestinationURL: a)
        #expect(try scan(dir).isEmpty)
        #expect(try scan(dir, ScanOptions(followLinks: true)).isEmpty)
    }

    @Test func keepRules() throws {
        let old = DuplicateFile(url: URL(fileURLWithPath: "/a/long/path/x"), size: 1, modified: Date(timeIntervalSince1970: 1))
        let new = DuplicateFile(url: URL(fileURLWithPath: "/b/x"), size: 1, modified: Date(timeIntervalSince1970: 9))
        let group = DuplicateGroup(size: 1, files: [old, new])
        #expect(Duplicates.keeper(in: group, rule: .newest) == new)
        #expect(Duplicates.keeper(in: group, rule: .oldest) == old)
        #expect(Duplicates.keeper(in: group, rule: .shortestPath) == new)
        #expect(Duplicates.keeper(in: group, preferring: URL(fileURLWithPath: "/a")) == old)
        #expect(Duplicates.extras(groups: [group], keeper: { _ in new }) == [old.url])
    }

    @Test func removalNeverTakesTheLastCopyAndSkipsChangedFiles() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["a", "b", "c"] { try write("dup dup", to: name, in: dir) }
        let group = try #require(try scan(dir).first)
        var trashed: [String] = []
        // Selecting everything leaves one behind.
        let all = Duplicates.remove(groups: [group], selection: Set(group.files.map(\.url))) { trashed.append($0.lastPathComponent) }
        #expect(trashed.count == 2 && all.removed.count == 2 && all.freed == 14)
        // A file modified after the scan is skipped.
        let target = group.files[0].url
        try Data("changed!".utf8).write(to: target)
        trashed = []
        let changed = Duplicates.remove(groups: [group], selection: [target]) { trashed.append($0.lastPathComponent) }
        #expect(trashed.isEmpty && changed.skipped.count == 1)
    }
}
