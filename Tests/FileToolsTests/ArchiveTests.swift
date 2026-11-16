import Testing
import Foundation
@testable import FileTools

@Suite struct ArchiveTests {
    @Test func unsafeNames() {
        #expect(Archive.isUnsafe("../x") && Archive.isUnsafe("a/../../x") && Archive.isUnsafe("/etc/passwd"))
        #expect(!Archive.isUnsafe("a/b..c/d") && !Archive.isUnsafe("./a"))
        #expect(Archive.isMacLeftover("__MACOSX/a") && Archive.isMacLeftover("x/.DS_Store") && Archive.isMacLeftover("x/._a"))
    }

    @Test func baseNames() {
        #expect(Archive.baseName(URL(fileURLWithPath: "/a/photos.tar.gz")) == "photos")
        #expect(Archive.baseName(URL(fileURLWithPath: "/a/doc.zip")) == "doc")
    }

    @Test func passwordNeverGoesThroughAShell() {
        let args = Archive.createArguments(format: .zip, output: URL(fileURLWithPath: "/o/a.zip"), items: [URL(fileURLWithPath: "/s/-odd name; rm -rf ~")], password: "p w;$(x)", encryption: .aes256)
        #expect(args.contains("p w;$(x)"))
        #expect(args.contains("./-odd name; rm -rf ~"))
        #expect(Archive.extractArguments(URL(fileURLWithPath: "/a.zip"), into: URL(fileURLWithPath: "/d"), password: nil).contains(Archive.placeholderPassword))
    }

    @Test func totalSizeParsing() {
        let text = """
        drwxr-xr-x  0 501    0           0 Nov 12 02:36 d/
        -rw-r--r--  0 501    0         300 Nov 12 02:36 d/a b.txt
        -rw-r--r--  0 501    0          12 Nov 12  2019 d/c.txt
        """
        #expect(Archive.parseTotalSize(text) == 312)
    }

    @Test func expansionWarnings() {
        let big = ArchiveListing(names: [], totalSize: 20_000_000_000, unsafeNames: [])
        #expect(Archive.expansionWarning(listing: big, archiveSize: 10_000_000_000) != nil)
        let bomb = ArchiveListing(names: [], totalSize: 500_000_000, unsafeNames: [])
        #expect(Archive.expansionWarning(listing: bomb, archiveSize: 1_000) != nil)
        let normal = ArchiveListing(names: [], totalSize: 5_000, unsafeNames: [])
        #expect(Archive.expansionWarning(listing: normal, archiveSize: 1_000) == nil)
    }

    private func sampleFolder(_ dir: URL) throws -> URL {
        let folder = dir.appendingPathComponent("Sample")
        try write("hello", to: "Sample/a.txt", in: dir)
        try write("world", to: "Sample/sub/b.txt", in: dir)
        try write("junk", to: "Sample/.DS_Store", in: dir)
        return folder
    }

    @Test func zipRoundTripSkipsDSStore() async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("out.zip")
        try await Archive.create(format: .zip, output: zip, items: [try sampleFolder(dir)], password: nil, encryption: .aes256)
        let listing = try await Archive.list(zip)
        #expect(listing.names.contains("Sample/a.txt") && !listing.names.contains { $0.hasSuffix(".DS_Store") })
        #expect(listing.totalSize == 10)
        let out = dir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await Archive.extract(zip, into: out, password: nil, skipMacLeftovers: true)
        #expect(result.folder.lastPathComponent == "out")
        #expect(try String(contentsOf: result.folder.appendingPathComponent("Sample/sub/b.txt"), encoding: .utf8) == "world")
    }

    @Test func tarGzRoundTrip() async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let tgz = dir.appendingPathComponent("out.tar.gz")
        try await Archive.create(format: .tarGz, output: tgz, items: [try sampleFolder(dir)], password: nil, encryption: .aes256)
        let out = dir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await Archive.extract(tgz, into: out, password: nil, skipMacLeftovers: true)
        #expect(result.folder.lastPathComponent == "out")
        #expect(try String(contentsOf: result.folder.appendingPathComponent("Sample/a.txt"), encoding: .utf8) == "hello")
    }

    @Test(arguments: [ZipEncryption.aes256, .zipCrypto]) func passwordProtectedZip(_ encryption: ZipEncryption) async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("secret.zip")
        try await Archive.create(format: .zip, output: zip, items: [try sampleFolder(dir)], password: "pa ss;$(x)'\"", encryption: encryption)
        let out = dir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // No password, then a wrong one: clear errors, no hang.
        await #expect(throws: (any Error).self) { _ = try await Archive.extract(zip, into: out, password: nil, skipMacLeftovers: true) }
        do { _ = try await Archive.extract(zip, into: out, password: "nope", skipMacLeftovers: true); Issue.record("wrong password accepted") }
        catch { #expect(error.localizedDescription.contains("password")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
        let result = try await Archive.extract(zip, into: out, password: "pa ss;$(x)'\"", skipMacLeftovers: true)
        #expect(try String(contentsOf: result.folder.appendingPathComponent("Sample/a.txt"), encoding: .utf8) == "hello")
    }

    @Test func pathTraversalNeverEscapes() async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("evil.zip")
        let script = "import zipfile,sys\nz=zipfile.ZipFile(sys.argv[1],'w')\nz.writestr('../escape.txt','x')\nz.writestr('ok/f.txt','z')\nz.close()\n"
        try write(script, to: "mk.py", in: dir)
        let make = Process()
        make.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        make.arguments = [dir.appendingPathComponent("mk.py").path, zip.path]
        try make.run(); make.waitUntilExit()
        let listing = try await Archive.list(zip)
        #expect(listing.unsafeNames == ["../escape.txt"])
        let out = dir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = try await Archive.extract(zip, into: out, password: nil, skipMacLeftovers: true)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("escape.txt").path))
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("escape.txt").path))
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("evil/ok/f.txt").path))
    }

    @Test func notAnArchiveFailsCleanly() async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let fake = try write("not an archive", to: "fake.zip", in: dir)
        await #expect(throws: (any Error).self) { _ = try await Archive.list(fake) }
        await #expect(throws: (any Error).self) { _ = try await Archive.extract(fake, into: dir, password: nil, skipMacLeftovers: true) }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("fake").path))
    }
}

@Suite struct ArchiveLinkAndQuarantineTests {
    private func makeLinks(in root: URL) throws {
        let fm = FileManager.default
        try write("ok", to: "real.txt", in: root)
        try fm.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("good").path, withDestinationPath: "real.txt")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("sub/up-good").path, withDestinationPath: "../real.txt")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("dangling-abs").path, withDestinationPath: "/nonexistent/target")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("abs").path, withDestinationPath: "/etc/hosts")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("dangling-up").path, withDestinationPath: "../outside-missing")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("sub/deep-up").path, withDestinationPath: "../../x")
    }

    @Test func linkEscapeIsLexical() {
        let root = URL(fileURLWithPath: "/tmp/r/out")
        #expect(Archive.linkEscapes(target: "/etc/passwd", linkParent: root, root: root))
        #expect(Archive.linkEscapes(target: "../x", linkParent: root, root: root))
        #expect(Archive.linkEscapes(target: "a/../../x", linkParent: root, root: root))
        #expect(!Archive.linkEscapes(target: "a/../b", linkParent: root, root: root))
        #expect(!Archive.linkEscapes(target: "../b", linkParent: root.appendingPathComponent("sub"), root: root))
    }

    @Test func removesAbsoluteAndEscapingLinksEvenWhenDangling() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try makeLinks(in: root)
        let removed = try Archive.removeEscapingLinks(in: root)
        #expect(removed == 4)
        let left = Set(try FileManager.default.subpathsOfDirectory(atPath: root.path))
        #expect(left.contains("good") && left.contains("sub/up-good") && left.contains("real.txt"))
        #expect(!left.contains("dangling-abs") && !left.contains("abs") && !left.contains("dangling-up") && !left.contains("sub/deep-up"))
    }

    @Test func quarantineIsCopiedToEveryItem() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("out")
        try write("a", to: "out/a.txt", in: dir)
        try write("b", to: "out/sub/b.txt", in: dir)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "a.txt")
        let archive = try write("zip", to: "x.zip", in: dir)
        let value = Data("0083;5f000000;Safari;".utf8)
        #expect(setxattr(archive.path, Archive.quarantineAttribute, (value as NSData).bytes, value.count, 0, 0) == 0)
        #expect(Archive.quarantineValue(of: archive) == value)
        try Archive.propagateQuarantine(try #require(Archive.quarantineValue(of: archive)), to: root)
        for path in ["out", "out/a.txt", "out/sub", "out/sub/b.txt", "out/link"] {
            #expect(Archive.quarantineValue(of: dir.appendingPathComponent(path)) == value, "\(path)")
        }
        #expect(Archive.quarantineValue(of: dir.appendingPathComponent("missing")) == nil)
    }

    @Test func extractCarriesQuarantineFromArchive() async throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let tgz = dir.appendingPathComponent("q.tar.gz")
        try write("hello", to: "Src/a.txt", in: dir)
        try await Archive.create(format: .tarGz, output: tgz, items: [dir.appendingPathComponent("Src")], password: nil, encryption: .aes256)
        let value = Data("0083;5f000000;Safari;".utf8)
        #expect(setxattr(tgz.path, Archive.quarantineAttribute, (value as NSData).bytes, value.count, 0, 0) == 0)
        let out = dir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await Archive.extract(tgz, into: out, password: nil, skipMacLeftovers: true)
        #expect(Archive.quarantineValue(of: result.folder.appendingPathComponent("Src/a.txt")) == value)
        #expect(Archive.quarantineValue(of: result.folder) == value)
    }
}
