import Testing
import Foundation
@testable import FileTools

@Suite struct OrganizeTests {
    private let rules = Organize.defaultRules

    @Test func hostExtraction() {
        #expect(Organize.host(of: ["https://www.example.com/a.jpg", "https://other.com"]) == "example.com")
        #expect(Organize.host(of: ["data:image/png;base64,AAAA", "https://pbs.twimg.com/x.jpg"]) == "pbs.twimg.com")
        #expect(Organize.host(of: ["file:///tmp/a.jpg"]) == nil)
        #expect(Organize.host(of: []) == nil)
    }

    @Test func namedSources() {
        #expect(Organize.sourceName(host: "pbs.twimg.com", rules: rules) == "X")
        #expect(Organize.sourceName(host: "x.com", rules: rules) == "X")
        #expect(Organize.sourceName(host: "scontent.cdninstagram.com", rules: rules) == "Instagram")
        #expect(Organize.sourceName(host: "i.redd.it", rules: rules) == "Reddit")
        #expect(Organize.sourceName(host: "i.pinimg.com", rules: rules) == "Pinterest")
        #expect(Organize.sourceName(host: "notx.com", rules: rules) == "notx.com")
        #expect(Organize.sourceName(host: "images.unsplash.com", rules: rules) == "unsplash.com")
        #expect(Organize.sourceName(host: "news.bbc.co.uk", rules: rules) == "bbc.co.uk")
    }

    @Test func customRulesWin() {
        let custom = [SourceRule(host: "unsplash.com", name: "Unsplash")]
        #expect(Organize.sourceName(host: "images.unsplash.com", rules: custom) == "Unsplash")
    }

    @Test func rulesPersist() throws {
        let defaults = try #require(UserDefaults(suiteName: "FileToolsTests-\(UUID().uuidString)"))
        #expect(Organize.loadRules(defaults) == Organize.defaultRules)
        let custom = [SourceRule(host: "a.com", name: "A")]
        Organize.saveRules(custom, defaults)
        #expect(Organize.loadRules(defaults) == custom)
    }

    @Test func safeNames() {
        #expect(Organize.safeName("a/b:c") == "a-b-c")
        #expect(Organize.safeName("..hidden") == "hidden")
        #expect(Organize.safeName("  ") == "Unknown")
    }

    @Test func whereFromsAttributeRoundTrips() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = try write("img", to: "a.jpg", in: dir)
        #expect(Organize.whereFroms(file).isEmpty)
        try Organize.setWhereFroms(["https://pbs.twimg.com/media/a.jpg", "https://x.com/post"], on: file)
        #expect(Organize.whereFroms(file) == ["https://pbs.twimg.com/media/a.jpg", "https://x.com/post"])
    }

    @Test func entriesPlanAndPlace() throws {
        let dir = try makeTempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try write("1", to: "a.jpg", in: dir), b = try write("2", to: "b.png", in: dir)
        try write("3", to: "notes.txt", in: dir)
        try write("4", to: "sub/deep.jpg", in: dir)
        try Organize.setWhereFroms(["https://i.redd.it/a.jpg"], on: a)
        let entries = try Organize.entries(in: dir, rules: rules)
        #expect(entries.map { $0.url.lastPathComponent } == ["a.jpg", "b.png"])
        #expect(entries.map(\.source) == ["Reddit", nil])
        #expect(Organize.planned(entries, includeUnknown: false).map(\.group) == ["Reddit"])
        let plan = Organize.planned(entries, includeUnknown: true)
        #expect(plan.map(\.group) == ["Reddit", "Unknown"])

        let out = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let made = try Organize.place(plan, into: out, move: false)
        #expect(made.map { $0.deletingLastPathComponent().lastPathComponent } == ["Reddit", "Unknown"])
        #expect(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: b.path))
        // Same names again: never overwrites.
        let again = try Organize.place(plan, into: out, move: true)
        #expect(again[0].lastPathComponent == "a 2.jpg")
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(try String(contentsOf: made[0], encoding: .utf8) == "1")
    }
}
