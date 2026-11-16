import Foundation
import Testing
@testable import MacSystemTools

private func place(_ path: String) -> Leftovers.Place {
    Leftovers.places.first { $0.path == path }!
}

@Test func leftoverMatchingUsesBundleIDAndSafeNames() {
    let caches = place("Caches"), prefs = place("Preferences"), groups = place("Group Containers")
    #expect(Leftovers.matches(entry: "com.foo.App", place: caches, bundleID: "com.foo.app", appName: "Foo"))
    #expect(Leftovers.matches(entry: "com.foo.app.plist", place: prefs, bundleID: "com.foo.app", appName: "Foo"))
    #expect(Leftovers.matches(entry: "com.foo.app.helper", place: caches, bundleID: "com.foo.app", appName: "Foo"))
    #expect(!Leftovers.matches(entry: "com.foo.application", place: caches, bundleID: "com.foo.app", appName: "Foo"))
    #expect(Leftovers.matches(entry: "ABCDE12345.com.foo.app", place: groups, bundleID: "com.foo.app", appName: "Foo"))
    #expect(!Leftovers.matches(entry: "ABCDE12345.com.foo.app", place: caches, bundleID: "com.foo.app", appName: "Foo"))
    // Name matches only for distinctive names in places that use them.
    #expect(Leftovers.matches(entry: "Rectangle", place: place("Application Support"), bundleID: nil, appName: "Rectangle"))
    #expect(!Leftovers.matches(entry: "Rectangle", place: prefs, bundleID: nil, appName: "Rectangle"))
    #expect(!Leftovers.matches(entry: "Mail", place: caches, bundleID: nil, appName: "Mail"))
}

@Test func findsLeftoversInTempLibrary() throws {
    let temp = try TempDir()
    try temp.file("Library/Application Support/Rectangle/config.json")
    try temp.file("Library/Caches/com.knollsoft.Rectangle/cache.db")
    try temp.file("Library/Preferences/com.knollsoft.Rectangle.plist")
    try temp.file("Library/Preferences/ByHost/com.knollsoft.Rectangle.1234-ABCD.plist")
    try temp.folder("Library/Containers/com.knollsoft.Rectangle")
    try temp.folder("Library/Saved Application State/com.knollsoft.Rectangle.savedState")
    try temp.file("Library/Preferences/com.other.thing.plist")
    let found = Leftovers.find(bundleID: "com.knollsoft.Rectangle", appName: "Rectangle", home: temp.url)
    #expect(Set(found.map(\.url.lastPathComponent)) == [
        "Rectangle", "com.knollsoft.Rectangle", "com.knollsoft.Rectangle.plist", "com.knollsoft.Rectangle.1234-ABCD.plist",
        "com.knollsoft.Rectangle.savedState",
    ])
    #expect(found.filter { $0.url.lastPathComponent == "com.knollsoft.Rectangle" }.count == 2)
    #expect(Leftovers.find(bundleID: "com.apple.Safari", appName: "Safari", home: temp.url).isEmpty)
}

@Test func bundleIDsAreRecoveredFromEntryNames() {
    #expect(Leftovers.bundleID(fromEntry: "com.foo.app.plist", place: place("Preferences")) == "com.foo.app")
    #expect(Leftovers.bundleID(fromEntry: "com.foo.app.savedState", place: place("Saved Application State")) == "com.foo.app")
    #expect(Leftovers.bundleID(fromEntry: "ABCDE12345.com.foo.app", place: place("Group Containers")) == "com.foo.app")
    #expect(Leftovers.bundleID(fromEntry: "group.com.foo.app", place: place("Group Containers")) == "com.foo.app")
    #expect(Leftovers.bundleID(fromEntry: "com.foo.app.0A1B-2C3D", place: place("Preferences/ByHost")) == "com.foo.app")
    #expect(Leftovers.bundleID(fromEntry: "Rectangle", place: place("Caches")) == nil)
    #expect(Leftovers.bundleID(fromEntry: "foo.bar", place: place("Caches")) == nil)
    #expect(Leftovers.bundleID(fromEntry: "random.words.here", place: place("Caches")) == nil)
}

@Test func orphansExcludeInstalledAppsHelpersAndApple() throws {
    let installed: Set<String> = ["com.foo.app"]
    #expect(!Leftovers.isOrphan("com.foo.app", installed: installed))
    #expect(!Leftovers.isOrphan("com.foo.app.helper", installed: installed))
    #expect(!Leftovers.isOrphan("com.apple.Music", installed: installed))
    #expect(Leftovers.isOrphan("com.gone.app", installed: installed))

    let temp = try TempDir()
    try temp.file("Library/Caches/com.gone.app/x", bytes: 100)
    try temp.file("Library/Preferences/com.gone.app.plist")
    try temp.file("Library/Preferences/com.foo.app.plist")
    try temp.file("Library/Preferences/com.apple.dock.plist")
    let groups = Leftovers.orphans(home: temp.url, installed: installed)
    #expect(groups.map(\.bundleID) == ["com.gone.app"])
    #expect(groups.first?.items.count == 2)
}

@Test func leftoversOfAnotherInstalledAppStartUnselected() throws {
    let temp = try TempDir()
    try temp.file("Library/Caches/com.foo.app/x")
    try temp.file("Library/Caches/com.foo.app.pro/x")      // belongs to the installed "Pro" app
    try temp.file("Library/Application Support/Fooapp/x")  // name-only match
    try temp.file("Library/LaunchAgents/com.foo.app.plist")
    let installed: Set<String> = ["com.foo.app", "com.foo.app.pro"]
    let found = Leftovers.find(bundleID: "com.foo.app", appName: "Fooapp", home: temp.url, installedIDs: installed)
    func item(_ name: String, _ place: String) -> Leftover? { found.first { $0.url.lastPathComponent == name && $0.place == place } }
    #expect(item("com.foo.app", "Caches")?.selectedByDefault == true)
    #expect(item("com.foo.app.pro", "Caches")?.selectedByDefault == false)
    #expect(item("Fooapp", "Application Support")?.selectedByDefault == false)
    #expect(item("com.foo.app.plist", "LaunchAgents")?.selectedByDefault == false)
    #expect(item("com.foo.app.plist", "LaunchAgents")?.warning != nil)
}

@Test func orphanScanSkipsLoadedLaunchJobsAndFlagsLaunchItems() throws {
    let output = "PID\tStatus\tLabel\n123\t0\tcom.gone.loaded.helper\n-\t0\tcom.other.thing\n"
    let labels = Leftovers.parseLoadedLabels(output)
    #expect(labels == ["com.gone.loaded.helper", "com.other.thing"])
    #expect(Leftovers.isLoaded("com.gone.loaded", labels: labels))
    let temp = try TempDir()
    try temp.file("Library/Caches/com.gone.loaded/x")
    try temp.file("Library/Caches/com.gone.free/x")
    try temp.file("Library/LaunchAgents/com.gone.free.plist")
    let groups = Leftovers.orphans(home: temp.url, installed: [], loadedLabels: labels)
    #expect(groups.map(\.bundleID) == ["com.gone.free"])
    let agent = try #require(groups.first?.items.first { $0.place == "LaunchAgents" })
    #expect(!agent.selectedByDefault && agent.warning != nil)
}
