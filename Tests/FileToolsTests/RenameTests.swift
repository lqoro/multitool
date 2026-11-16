import Testing
import Foundation
@testable import FileTools

@Suite struct RenameTests {
    private func input(_ name: String, in dir: String = "/tmp/x", created: Double = 0) -> RenameInput {
        RenameInput(url: URL(fileURLWithPath: "\(dir)/\(name)"), created: Date(timeIntervalSince1970: created), modified: Date(timeIntervalSince1970: created))
    }
    private func names(_ files: [String], _ options: RenameOptions, exists: @escaping (URL) -> Bool = { _ in false }) -> [String] {
        Rename.plan(files.map { input($0) }, options: options, exists: exists).items.map(\.newName)
    }

    @Test func replaceKeepsExtension() {
        var o = RenameOptions(); o.find = "img"; o.replacement = "photo"
        #expect(names(["IMG_1.jpg", "a.img.png"], o) == ["photo_1.jpg", "a.photo.png"])
        o.caseSensitive = true
        #expect(names(["IMG_1.jpg"], o) == ["IMG_1.jpg"])
    }

    @Test func replaceCanTouchExtension() {
        var o = RenameOptions(); o.find = "jpeg"; o.replacement = "jpg"; o.includeExtension = true
        #expect(names(["a.jpeg"], o) == ["a.jpg"])
    }

    @Test func regexWithGroups() {
        var o = RenameOptions(); o.useRegex = true; o.find = #"(\d+)-(\w+)"#; o.replacement = "$2_$1"
        #expect(names(["12-abc.txt"], o) == ["abc_12.txt"])
    }

    @Test func badRegexIsReported() {
        var o = RenameOptions(); o.useRegex = true; o.find = "("
        let plan = Rename.plan([input("a.txt")], options: o)
        #expect(plan.optionsError != nil)
        #expect(!plan.canApply)
    }

    @Test func addTextAtEitherEnd() {
        var o = RenameOptions(); o.mode = .add; o.addText = "X"
        #expect(names(["a.txt", "noext"], o) == ["Xa.txt", "Xnoext"])
        o.addAtStart = false
        #expect(names(["a.txt", "noext"], o) == ["aX.txt", "noextX"])
    }

    @Test func numbering() {
        var o = RenameOptions(); o.mode = .format; o.startNumber = 8; o.digits = 3; o.separator = "-"
        #expect(names(["a.txt", "b.txt", "c.txt"], o) == ["a-008.txt", "b-009.txt", "c-010.txt"])
        o.useCustomName = true; o.customName = "Trip"; o.appendBefore = true
        #expect(names(["a.txt"], o) == ["008-Trip.txt"])
    }

    @Test func dateFromFile() {
        var o = RenameOptions(); o.mode = .format; o.appendDate = true; o.dateSource = .created; o.dateFormat = "yyyyMMdd"
        let plan = Rename.plan([input("a.txt", created: 86_400 * 365)], options: o)
        #expect(plan.items[0].newName.hasPrefix("a ") && plan.items[0].newName.hasSuffix(".txt"))
        #expect(plan.items[0].newName.contains("1971") || plan.items[0].newName.contains("1970"))
        o.dateSource = .today
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(Rename.plan([input("a.txt")], options: o, now: now).items[0].newName == "a 20231114.txt")
    }

    @Test func caseConversions() {
        var o = RenameOptions(); o.mode = .changeCase
        o.caseStyle = .upper
        #expect(names(["hello World.txt"], o) == ["HELLO WORLD.txt"])
        o.caseStyle = .title
        #expect(names(["hello world.txt"], o) == ["Hello World.txt"])
        o.caseStyle = .sentence
        #expect(names(["hELLO wORLD.txt"], o) == ["Hello world.txt"])
        o.caseStyle = .lower; o.includeExtension = true
        #expect(names(["ABC.TXT"], o) == ["abc.txt"])
    }

    @Test func renamingOntoAnotherListedFileIsFine() {
        // Both get a prefix, so a swap-like clash cannot happen even though both names exist on disk.
        var o = RenameOptions(); o.mode = .add; o.addText = "x"
        let onDisk: (URL) -> Bool = { ["a.txt", "b.txt"].contains($0.lastPathComponent) }
        let plan = Rename.plan([input("a.txt"), input("b.txt")], options: o, exists: onDisk)
        #expect(plan.conflictCount == 0 && plan.changes.count == 2)
    }

    @Test func renamingOntoAnUnchangedListedFileConflicts() {
        var o = RenameOptions(); o.find = "a"; o.replacement = "b"
        let plan = Rename.plan([input("a.txt"), input("b.txt")], options: o, exists: { _ in true })
        #expect(plan.items[0].status == .conflict("Another file in the list gets the same name"))
    }

    @Test func duplicateTargetsConflict() {
        var o = RenameOptions(); o.find = "-copy"; o.replacement = ""
        let plan = Rename.plan([input("a-copy.txt"), input("a-copy-copy.txt")], options: o, exists: { _ in false })
        #expect(plan.items.map(\.newName) == ["a.txt", "a.txt"])
        #expect(plan.conflictCount == 2)
        #expect(!plan.canApply)
    }

    @Test func existingFileOnDiskConflicts() {
        var o = RenameOptions(); o.find = "old"; o.replacement = "new"
        let existing: (URL) -> Bool = { $0.lastPathComponent == "new.txt" }
        let blocked = Rename.plan([input("old.txt")], options: o, exists: existing)
        #expect(blocked.conflictCount == 1)
        let free = Rename.plan([input("old.txt")], options: o, exists: { _ in false })
        #expect(free.items[0].status == .ready)
    }

    @Test func invalidNames() {
        #expect(Rename.invalidReason("") != nil)
        #expect(Rename.invalidReason("a/b") != nil)
        #expect(Rename.invalidReason(String(repeating: "a", count: 300)) != nil)
        #expect(Rename.invalidReason("fine.txt") == nil)
        var o = RenameOptions(); o.find = "a"; o.replacement = "/"
        #expect(Rename.plan([input("a.txt")], options: o).conflictCount == 1)
    }

    @Test func sorting() {
        let items = [input("b.txt", created: 1), input("a.txt", created: 2), input("a10.txt", created: 3), input("a9.txt", created: 4)]
        #expect(Rename.sorted(items, by: .name, ascending: true).map { $0.url.lastPathComponent } == ["a.txt", "a9.txt", "a10.txt", "b.txt"])
        #expect(Rename.sorted(items, by: .created, ascending: false).first?.url.lastPathComponent == "a9.txt")
    }

    // MARK: Real files in a temp folder

    private func inputs(_ urls: [URL]) -> [RenameInput] {
        urls.map { RenameInput(url: $0, created: Date(), modified: Date()) }
    }

    @Test func applyThenUndoRestoresEverything() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("A", to: "a.txt", in: dir), b = try write("B", to: "b.txt", in: dir)
        var o = RenameOptions(); o.mode = .format; o.startNumber = 1; o.digits = 2; o.useCustomName = true; o.customName = "pic"; o.separator = "_"
        let plan = Rename.plan(inputs([a, b]), options: o)
        #expect(plan.canApply)
        let moves = try Rename.apply(Rename.moves(from: plan))
        #expect(try String(contentsOf: dir.appendingPathComponent("pic_01.txt"), encoding: .utf8) == "A")
        #expect(try String(contentsOf: dir.appendingPathComponent("pic_02.txt"), encoding: .utf8) == "B")
        #expect(!FileManager.default.fileExists(atPath: a.path))
        try Rename.undo(moves)
        #expect(try String(contentsOf: a, encoding: .utf8) == "A")
        #expect(try String(contentsOf: b, encoding: .utf8) == "B")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["a.txt", "b.txt"])
    }

    @Test func swapAndChainWork() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("A", to: "a.txt", in: dir), b = try write("B", to: "b.txt", in: dir)
        _ = try Rename.apply([
            .init(from: a, to: dir.appendingPathComponent("b.txt")),
            .init(from: b, to: dir.appendingPathComponent("a.txt")),
        ])
        #expect(try String(contentsOf: a, encoding: .utf8) == "B")
        #expect(try String(contentsOf: b, encoding: .utf8) == "A")
    }

    @Test func caseOnlyRename() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("A", to: "abc.txt", in: dir)
        var o = RenameOptions(); o.mode = .changeCase; o.caseStyle = .upper
        let plan = Rename.plan(inputs([a]), options: o)
        #expect(plan.items[0].status == .ready)
        _ = try Rename.apply(Rename.moves(from: plan))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["ABC.txt"])
    }

    @Test func failedApplyRollsBack() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("A", to: "a.txt", in: dir)
        let missing = dir.appendingPathComponent("ghost.txt")
        #expect(throws: (any Error).self) {
            _ = try Rename.apply([.init(from: a, to: dir.appendingPathComponent("z.txt")), .init(from: missing, to: dir.appendingPathComponent("y.txt"))])
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["a.txt"])
    }
}
