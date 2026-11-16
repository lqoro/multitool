import Foundation
import Testing
import KitCore
@testable import MacSystemTools

// MARK: Eject

@Test func volumeKindRules() {
    var root = VolumeFacts(path: "/", name: "Macintosh HD")
    root.isRoot = true
    #expect(Volumes.kind(of: root) == nil)

    var data = VolumeFacts(path: "/System/Volumes/Data", name: "Data")
    data.isInternal = true
    #expect(Volumes.kind(of: data) == nil)

    var internalPartition = VolumeFacts(path: "/Volumes/Other", name: "Other")
    internalPartition.isInternal = true
    #expect(Volumes.kind(of: internalPartition) == nil)

    var usb = VolumeFacts(path: "/Volumes/Stick", name: "Stick")
    usb.isInternal = false
    usb.isEjectable = true
    usb.busProtocol = "USB"
    #expect(Volumes.kind(of: usb) == .external)

    var image = usb
    image.busProtocol = "Disk Image"
    #expect(Volumes.kind(of: image) == .diskImage)

    var card = VolumeFacts(path: "/Volumes/SD", name: "SD")
    card.isInternal = true
    card.isRemovable = true
    card.busProtocol = "Secure Digital"
    #expect(Volumes.kind(of: card) == .card)

    var share = VolumeFacts(path: "/Volumes/share", name: "share")
    share.isLocal = false
    #expect(Volumes.kind(of: share) == .network)
}

@Test func busProtocolParsingAndRealListing() async throws {
    let plist = try PropertyListSerialization.data(fromPropertyList: ["BusProtocol": "USB"], format: .xml, options: 0)
    #expect(Volumes.parseBusProtocol(plist) == "USB")
    #expect(Volumes.parseBusProtocol(Data()) == nil)
    let root = try await Shell.runChecked(Volumes.diskutil, Volumes.infoArguments(path: "/"))
    #expect(Volumes.parseBusProtocol(Data(root.stdout.utf8)) != nil)
    let volumes = await Volumes.list()
    #expect(!volumes.contains { $0.url.path == "/" })
}

// MARK: Login & background items

@Test func parsesLaunchdState() {
    let disabled = """
    \tdisabled services = {
    \t\t"com.foo.agent" => disabled
    \t\t"com.bar.agent" => enabled
    \t\t"com.old.agent" => true
    \t}
    """
    #expect(LaunchItems.parseDisabled(disabled) == ["com.foo.agent": true, "com.bar.agent": false, "com.old.agent": true])

    let list = "PID\tStatus\tLabel\n-\t0\tcom.idle.agent\n412\t0\tcom.busy.agent\n"
    let parsed = LaunchItems.parseList(list)
    #expect(parsed.keys.sorted() == ["com.busy.agent", "com.idle.agent"])
    #expect(parsed["com.busy.agent"] == .some(412))
    #expect(parsed["com.idle.agent"] == .some(nil))
}

@Test func parsesLaunchPlistsAndTogglesOnlyUserAgents() throws {
    let url = URL(fileURLWithPath: "/tmp/com.foo.agent.plist")
    let item = try #require(LaunchItems.parse(plist: [
        "Label": "com.foo.agent", "ProgramArguments": ["/Applications/Foo.app/Contents/MacOS/helper", "--quiet"],
        "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false],
    ], url: url, scope: .userAgent))
    #expect(item.program == "/Applications/Foo.app/Contents/MacOS/helper")
    #expect(item.runAtLoad && item.keepAlive)
    #expect(item.canToggle)

    let daemon = try #require(LaunchItems.parse(plist: ["Label": "com.foo.daemon", "Program": "/usr/local/bin/d"], url: url, scope: .globalDaemon))
    #expect(!daemon.canToggle)
    let apple = try #require(LaunchItems.parse(plist: ["Label": "com.apple.thing"], url: url, scope: .globalAgent))
    #expect(apple.isApple && !apple.canToggle)

    #expect(LaunchItems.toggleCommands(for: item, enable: false, domain: "gui/501") == [
        ["disable", "gui/501/com.foo.agent"], ["bootout", "gui/501", url.path],
    ])
    #expect(LaunchItems.toggleCommands(for: item, enable: true, domain: "gui/501") == [
        ["enable", "gui/501/com.foo.agent"], ["bootstrap", "gui/501", url.path],
    ])
}

@Test func loadsLaunchAgentsFromTempHome() async throws {
    let temp = try TempDir()
    try temp.plist("Library/LaunchAgents/com.test.agent.plist", ["Label": "com.test.agent", "Program": "/bin/echo"])
    try temp.file("Library/LaunchAgents/notes.txt")
    let items = LaunchItems.load(home: temp.url, includeApple: false)
    #expect(items.contains { $0.label == "com.test.agent" && $0.scope == .userAgent })
    #expect(!items.contains { $0.scope == .appleAgent })

    let real = try await Shell.runChecked(LaunchItems.launchctl, LaunchItems.printDisabledArguments(domain: LaunchItems.userDomain()))
    _ = LaunchItems.parseDisabled(real.stdout)
    let list = try await Shell.runChecked(LaunchItems.launchctl, LaunchItems.listArguments)
    #expect(!LaunchItems.parseList(list.stdout).isEmpty)
}

@Test func parsesLoginItemsScriptOutput() {
    let apps = LaunchItems.parseLoginItems("Rectangle\t/Applications/Rectangle.app\nOdd, Name\t\n\n")
    #expect(apps == [.init(name: "Rectangle", path: "/Applications/Rectangle.app"), .init(name: "Odd, Name", path: "")])
}

// MARK: Reset permissions

@Test func tccResetArgumentsRequireAValidBundleID() throws {
    let camera = try #require(TCCService.services.first { $0.id == "Camera" })
    #expect(TCCService.resetArguments(service: camera, bundleID: "com.foo.app") == ["reset", "Camera", "com.foo.app"])
    #expect(TCCService.resetArguments(service: .all, bundleID: "com.foo.app") == ["reset", "All", "com.foo.app"])
    #expect(TCCService.resetArguments(service: camera, bundleID: nil) == nil)
    #expect(TCCService.resetArguments(service: camera, bundleID: "") == nil)
    #expect(TCCService.resetArguments(service: camera, bundleID: "com.foo app") == nil)
    #expect(TCCService.services.count == 16)
    #expect(Set(TCCService.services.map(\.id)).count == 16)
    #expect(camera.settingsURL?.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
}
