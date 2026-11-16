import Foundation
import Testing
@testable import MacSystemTools

@Test func storageRulesProtectSystemAndStandardFolders() {
    let home = URL(fileURLWithPath: "/Users/someone")
    #expect(!StorageRules.canTrash(URL(fileURLWithPath: "/"), home: home))
    #expect(!StorageRules.canTrash(URL(fileURLWithPath: "/System/Library"), home: home))
    #expect(!StorageRules.canTrash(URL(fileURLWithPath: "/Library/Caches/x"), home: home))
    #expect(!StorageRules.canTrash(home, home: home))
    #expect(!StorageRules.canTrash(home.appendingPathComponent("Documents"), home: home))
    #expect(!StorageRules.canTrash(home.appendingPathComponent("Library/Preferences"), home: home))
    #expect(!StorageRules.canTrash(URL(fileURLWithPath: "/Users/other"), home: home))
    #expect(StorageRules.canTrash(home.appendingPathComponent("Library/Caches/com.foo"), home: home))
    #expect(StorageRules.canTrash(home.appendingPathComponent("Documents/big.mov"), home: home))
    #expect(StorageRules.canTrash(URL(fileURLWithPath: "/Applications/Foo.app"), home: home))
}

@Test func scannerSizesFoldersAndKeepsLargestFiles() throws {
    let temp = try TempDir()
    try temp.file("a/big.bin", bytes: 200_000)
    try temp.file("a/b/medium.bin", bytes: 50_000)
    try temp.file("small.txt", bytes: 10)
    try FileManager.default.createSymbolicLink(at: temp.url.appendingPathComponent("link"), withDestinationURL: temp.url.appendingPathComponent("a"))
    try temp.folder("skipme")
    try temp.file("skipme/huge.bin", bytes: 400_000)

    let root = temp.url.resolvingSymlinksInPath()
    let scan = StorageScanner.scan(root, skipping: [root.appendingPathComponent("skipme").path], keepLargest: 2)
    #expect(scan.fileCount == 3)
    #expect(scan.largestFiles.map(\.url.lastPathComponent) == ["big.bin", "medium.bin"])
    let a = try #require(scan.root.children.first { $0.url.lastPathComponent == "a" })
    #expect(a.size >= 250_000)
    #expect(scan.root.size >= a.size)
    #expect(!scan.root.children.contains { $0.url.lastPathComponent == "skipme" })

    let entries = StorageScanner.entries(of: scan.root)
    #expect(entries.first?.url.lastPathComponent == "a")
    #expect(entries.contains { $0.url.lastPathComponent == "small.txt" && !$0.isFolder })

    let b = try #require(a.children.first)
    let before = scan.root.size
    StorageScanner.remove(b)
    #expect(a.children.isEmpty)
    #expect(scan.root.size == before - b.size)
}

@Test func spaceHogsDescribeSimulatorsBackupsAndOldDownloads() throws {
    let sim = SpaceHogs.describeSimulator(device: ["name": "iPhone 16", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-18-2"], folderName: "UUID")
    #expect(sim.title == "iPhone 16")
    #expect(sim.detail == "iOS 18.2")

    let backup = SpaceHogs.describeBackup(info: ["Device Name": "My Phone", "Product Name": "iPhone 15", "Product Version": "18.1"], folderName: "x")
    #expect(backup.title == "My Phone")
    #expect(backup.detail.hasPrefix("iPhone 15 · iOS 18.1"))
    #expect(SpaceHogs.describeBackup(info: nil, folderName: "abc").title == "abc")

    let now = Date()
    #expect(SpaceHogs.isOld(now.addingTimeInterval(-91 * 86_400), now: now))
    #expect(!SpaceHogs.isOld(now.addingTimeInterval(-10 * 86_400), now: now))

    let temp = try TempDir()
    try temp.file("Downloads/new.zip")
    try temp.file("Downloads/old.zip", modified: now.addingTimeInterval(-200 * 86_400))
    let source = try #require(SpaceHogs.sources.first { $0.kind == .oldDownloads })
    // The added-to-folder date of a fresh file is now, so only files both old and not recently added count.
    let items = SpaceHogs.items(for: source, home: temp.url, now: now.addingTimeInterval(365 * 86_400))
    #expect(Set(items.map(\.title)) == ["new.zip", "old.zip"])
    #expect(SpaceHogs.items(for: source, home: temp.url, now: now).isEmpty)

    try temp.file("Library/Caches/com.foo.app/data", bytes: 100)
    let caches = try #require(SpaceHogs.sources.first { $0.id == "caches" })
    #expect(SpaceHogs.items(for: caches, home: temp.url).map(\.title) == ["com.foo.app"])
}
