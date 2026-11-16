import Foundation
import Testing
import KitCore
@testable import MacSystemTools

private func setting(_ key: String) -> HiddenSetting {
    HiddenSettings.catalog.first { $0.key == key }!
}

@Test func catalogIsConsistent() {
    let ids = HiddenSettings.catalog.map(\.id)
    #expect(Set(ids).count == ids.count)
    #expect(HiddenSettings.catalog.allSatisfy { HiddenSettings.groups.contains($0.group) })
    #expect(Set(HiddenSettings.catalog.map(\.group)) == Set(HiddenSettings.groups))
    for item in HiddenSettings.catalog {
        if case let .choice(options, defaultValue) = item.control {
            #expect(options.contains { $0.value == defaultValue }, "\(item.key) default missing from options")
        }
    }
}

@Test func togglesWriteOrRestoreDefault() {
    let hidden = setting("AppleShowAllFiles")
    #expect(!HiddenSettings.isOn(hidden, stored: nil))
    #expect(HiddenSettings.change(for: hidden, on: true) == .write(.bool(true)))
    #expect(HiddenSettings.change(for: hidden, on: false) == .restoreDefault)
    #expect(HiddenSettings.arguments(for: hidden, change: .write(.bool(true))) == ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", "true"])
    #expect(HiddenSettings.arguments(for: hidden, change: .restoreDefault) == ["delete", "com.apple.finder", "AppleShowAllFiles"])

    // Inverted: "Hide desktop icons" ON means CreateDesktop = false.
    let desktop = setting("CreateDesktop")
    #expect(!HiddenSettings.isOn(desktop, stored: nil))
    #expect(HiddenSettings.isOn(desktop, stored: .bool(false)))
    #expect(HiddenSettings.change(for: desktop, on: true) == .write(.bool(false)))
    #expect(HiddenSettings.change(for: desktop, on: false) == .restoreDefault)
}

@Test func choicesAndValueDecoding() {
    let delay = setting("autohide-delay")
    #expect(HiddenSettings.change(for: delay, choice: .float(0)) == .write(.float(0)))
    #expect(HiddenSettings.change(for: delay, choice: .float(0.5)) == .restoreDefault)
    #expect(HiddenSettings.arguments(for: delay, change: .write(.float(0))) == ["write", "com.apple.dock", "autohide-delay", "-float", "0.0"])
    #expect(PrefValue.from(NSNumber(value: 1), asBool: true) == .bool(true))
    #expect(PrefValue.from(NSNumber(value: 0.25), asBool: false) == .float(0.25))
    #expect(PrefValue.from(kCFBooleanTrue, asBool: false) == .bool(true))
    #expect(PrefValue.from("YES", asBool: true) == .bool(true))
    #expect(PrefValue.from("png", asBool: false) == .string("png"))
    #expect(PrefValue.from(nil, asBool: true) == nil)
    #expect(HiddenSettings.restarts(for: [setting("type"), setting("AppleShowAllFiles"), setting("autohide-delay"), setting("RichText")]) == [.dock, .finder, .systemUIServer])
    #expect(HiddenSettings.killallArguments(.dock) == ["Dock"])
}

@Test func readsStoredValuesFromExport() async throws {
    let export = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>autohide-delay</key><real>0.0</real>
    <key>showhidden</key><integer>1</integer>
    <key>mineffect</key><string>suck</string>
    </dict></plist>
    """
    let domain = HiddenSettings.parseExport(Data(export.utf8))
    #expect(HiddenSettings.storedValue(setting("autohide-delay"), in: domain) == .float(0))
    #expect(HiddenSettings.storedValue(setting("showhidden"), in: domain) == .bool(true))
    #expect(HiddenSettings.storedValue(setting("mineffect"), in: domain) == .string("suck"))
    #expect(HiddenSettings.storedValue(setting("static-only"), in: domain) == nil)

    // Read-only smoke test of the real command for every domain in the catalog.
    for name in Set(HiddenSettings.catalog.map(\.domain)) {
        let result = try await Shell.runChecked(HiddenSettings.defaults, HiddenSettings.exportArguments(domain: name))
        #expect(result.stdout.contains("<plist"), "\(name)")
    }
}
