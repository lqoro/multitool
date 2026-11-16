import Foundation
import Testing
@testable import MacSystemTools

@Test func registryListsEightToolsInOrder() async {
    let ids = await MainActor.run { MacSystemTools.all.map(\.id) }
    #expect(ids == ["mac.storage", "mac.battery", "mac.uninstall", "mac.eject", "mac.loginitems",
                    "mac.fixdamaged", "mac.resetpermissions", "mac.hiddensettings"])
    let categories = await MainActor.run { Set(MacSystemTools.all.map(\.category.rawValue)) }
    #expect(categories == ["mac"])
}

/// A throwaway folder that is removed when the test ends.
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("MacSystemToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, bytes: Int = 10, modified: Date? = nil) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: file)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path) }
        return file
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let folder = url.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func plist(_ path: String, _ value: Any) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
}

@Test func appBundleReadsInfoPlistAndValidatesBundleID() throws {
    let temp = try TempDir()
    try temp.plist("Demo.app/Contents/Info.plist", ["CFBundleName": "Demo", "CFBundleIdentifier": "com.example.demo", "CFBundleShortVersionString": "1.2"])
    let app = try #require(AppBundle(url: temp.url.appendingPathComponent("Demo.app")))
    #expect(app.name == "Demo")
    #expect(app.bundleID == "com.example.demo")
    #expect(app.version == "1.2")
    #expect(AppBundle(url: temp.url.appendingPathComponent("Missing.app")) == nil)
    #expect(AppBundle.isValidBundleID("com.foo-bar.App_1"))
    #expect(!AppBundle.isValidBundleID("-all"))
    #expect(!AppBundle.isValidBundleID("com.foo bar"))
    #expect(!AppBundle.isValidBundleID("com.foo;rm"))
    #expect(!AppBundle.isValidBundleID(""))
}

@Test func installedAppsAreFoundOnThisMac() {
    #expect(!AppBundle.installed().isEmpty)
}
