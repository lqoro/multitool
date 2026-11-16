import Foundation
import Testing
@testable import MacUtilityTools

@Test func registryHasEightToolsInOrder() async {
    let ids = await MainActor.run { MacUtilityTools.all.map(\.id) }
    #expect(ids == ["mac.speedtest", "mac.wifi", "mac.keepawake", "mac.presentation",
                    "mac.cleankeyboard", "mac.deadpixel", "mac.display", "mac.mouse"])
}

// MARK: Speed test

@Test func parsesNetworkQualityJSON() throws {
    let json = """
    {"base_rtt":18.5,"dl_throughput":245000000,"ul_throughput":22500000,"responsiveness":912.3,"interface_name":"en0"}
    """
    let result = try SpeedTest.parse(json, date: Date(timeIntervalSince1970: 0), sequential: true)
    #expect(result.downloadBps == 245_000_000)
    #expect(result.uploadBps == 22_500_000)
    #expect(result.latencyMs == 18.5)
    #expect(result.interface == "en0")
    #expect(result.responsivenessGrade == "High")
    #expect(result.sequential)
}

@Test func speedTestSkipsLeadingNoiseAndRejectsEmpty() throws {
    let result = try SpeedTest.parse("warning: x\n{\"dl_throughput\":1000}", date: Date(), sequential: false)
    #expect(result.downloadBps == 1000)
    #expect(throws: (any Error).self) { try SpeedTest.parse("{\"base_rtt\":10}", date: Date(), sequential: false) }
    #expect(throws: (any Error).self) { try SpeedTest.parse("garbage", date: Date(), sequential: false) }
}

@Test func speedFormattingAndGrades() {
    #expect(SpeedTest.formatSpeed(1_250_000_000) == "1.25 Gbps")
    #expect(SpeedTest.formatSpeed(145_000_000) == "145 Mbps")
    #expect(SpeedTest.formatSpeed(22_000_000) == "22.0 Mbps")
    #expect(SpeedTest.formatSpeed(850_000) == "850 Kbps")
    #expect(SpeedTest.formatSpeed(nil) == "–")
    #expect(SpeedTest.grade(rpm: 100) == "Low")
    #expect(SpeedTest.grade(rpm: 500) == "Medium")
    #expect(SpeedTest.arguments(sequential: false) == ["-c"])
    #expect(SpeedTest.arguments(sequential: true) == ["-c", "-s"])
}

@Test func speedHistoryRoundTripsAndCaps() {
    let one = SpeedTestResult(date: Date(timeIntervalSince1970: 5), downloadBps: 1, sequential: false)
    var history: [SpeedTestResult] = []
    for _ in 0..<(SpeedTest.historyLimit + 5) { history = SpeedTest.appending(one, to: history) }
    #expect(history.count == SpeedTest.historyLimit)
    #expect(SpeedTest.decodeHistory(SpeedTest.encodeHistory([one])) == [one])
    #expect(SpeedTest.decodeHistory(Data("nope".utf8)).isEmpty)
}

// MARK: Wi-Fi

@Test func wifiQRPayloadEscapes() {
    #expect(WiFi.escape(#"a;b,c:d"e\f"#) == #"a\;b\,c\:d\"e\\f"#)
    #expect(WiFi.qrPayload(ssid: "Home", password: "p;w", security: .wpa) == #"WIFI:T:WPA;S:Home;P:p\;w;;"#)
    #expect(WiFi.qrPayload(ssid: "Cafe", password: "ignored", security: .open) == "WIFI:T:nopass;S:Cafe;;")
    #expect(WiFi.qrPayload(ssid: "X", password: "y", security: .wep, hidden: true) == "WIFI:T:WEP;S:X;P:y;H:true;;")
    #expect(WiFi.passwordArguments(ssid: "Home") == ["find-generic-password", "-D", "AirPort network password", "-a", "Home", "-w"])
    #expect(WiFi.qrImage(payload: "WIFI:T:WPA;S:a;P:b;;", side: 256) != nil)
}

// MARK: Countdown / keep awake / clean keyboard

@Test func countdownMaths() {
    let now = Date(timeIntervalSince1970: 1000)
    #expect(Countdown.remaining(until: now.addingTimeInterval(41.2), now: now) == 42)
    #expect(Countdown.remaining(until: now.addingTimeInterval(-5), now: now) == 0)
    #expect(Countdown.format(42) == "0:42")
    #expect(Countdown.format(725) == "12:05")
    #expect(Countdown.format(7389) == "2:03:09")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let next = Countdown.nextOccurrence(hour: 0, minute: 10, after: now, calendar: calendar)
    #expect(next == Date(timeIntervalSince1970: 600 + 86_400))
    #expect(Countdown.nextOccurrence(hour: 25, minute: 0, after: now) == nil)
}

@Test func keepAwakePhases() {
    let now = Date()
    #expect(KeepAwakeLogic.endDate(for: .indefinitely, from: now) == nil)
    #expect(KeepAwakeLogic.endDate(for: .minutes(15), from: now) == now.addingTimeInterval(900))
    #expect(KeepAwakeLogic.phase(now: now, endsAt: now, onlyOnPower: false, onACPower: true) == .expired)
    #expect(KeepAwakeLogic.phase(now: now, endsAt: nil, onlyOnPower: true, onACPower: false) == .waitingForPower)
    #expect(KeepAwakeLogic.phase(now: now, endsAt: nil, onlyOnPower: true, onACPower: true) == .holding)
}

@Test func cleanKeyboardAlwaysReleases() {
    let now = Date()
    let deadline = CleanKeyboardLogic.deadline(seconds: 10_000, from: now)
    #expect(deadline == now.addingTimeInterval(TimeInterval(CleanKeyboardLogic.maximumSeconds)))
    #expect(CleanKeyboardLogic.shouldBlock(now: now, deadline: deadline))
    #expect(!CleanKeyboardLogic.shouldBlock(now: deadline, deadline: deadline))
    #expect(CleanKeyboardLogic.label(seconds: 30) == "30 seconds")
    #expect(CleanKeyboardLogic.label(seconds: 60) == "1 minute")
    #expect(CleanKeyboardLogic.label(seconds: 120) == "2 minutes")
}

// MARK: Presentation

private final class FakeStore: PreferenceStore {
    var values: [String: Bool] = [:]
    func bool(_ key: String, domain: String) -> Bool? { values["\(domain)/\(key)"] }
    func set(_ value: Bool?, key: String, domain: String) { values["\(domain)/\(key)"] = value }
}

@Test func presentationRestoresExactPreviousState() {
    let store = FakeStore()
    store.values["com.apple.dock/autohide"] = false
    let (snapshot, restart) = PresentationLogic.enter(PresentationOptions(), store: store)
    #expect(Set(restart) == ["Finder", "Dock"])
    #expect(store.values["com.apple.finder/CreateDesktop"] == false)
    #expect(store.values["com.apple.dock/autohide"] == true)
    _ = PresentationLogic.leave(snapshot, store: store)
    #expect(store.values["com.apple.finder/CreateDesktop"] == nil)   // was unset before
    #expect(store.values["com.apple.dock/autohide"] == false)
}

@Test func presentationLeavesAlreadyHiddenDockAlone() {
    let store = FakeStore()
    store.values["com.apple.dock/autohide"] = true
    let (snapshot, restart) = PresentationLogic.enter(PresentationOptions(hideDesktopIcons: false), store: store)
    #expect(restart.isEmpty)
    #expect(PresentationLogic.leave(snapshot, store: store).isEmpty)
    #expect(store.values["com.apple.dock/autohide"] == true)
    #expect(PresentationLogic.parseShortcutList("Focus On\n\n  Focus Off \n") == ["Focus On", "Focus Off"])
}

// MARK: Dead pixel

@Test func deadPixelCyclingAndKeys() {
    #expect(DeadPixelLogic.colors.count == 9)
    #expect(DeadPixelLogic.step(8, by: 1) == 0)
    #expect(DeadPixelLogic.step(0, by: -1) == 8)
    #expect(DeadPixelLogic.action(keyCode: 53, characters: nil) == .exit)
    #expect(DeadPixelLogic.action(keyCode: 124, characters: nil) == .next)
    #expect(DeadPixelLogic.action(keyCode: 123, characters: nil) == .previous)
    #expect(DeadPixelLogic.action(keyCode: 4, characters: "H") == .toggleTip)
    #expect(DeadPixelLogic.action(keyCode: 0, characters: "a") == nil)
}

@Test func presentationPersistsSnapshotBeforeChangingAnything() {
    let store = FakeStore()
    store.values["com.apple.dock/autohide"] = false
    var seen: PresentationSnapshot?
    var dockWhenPersisted: Bool?
    let (snapshot, _) = PresentationLogic.enter(PresentationOptions(), store: store) { planned in
        seen = planned
        dockWhenPersisted = store.values["com.apple.dock/autohide"]
    }
    #expect(seen == snapshot)
    #expect(dockWhenPersisted == false)   // hook ran before the write
    #expect(store.values["com.apple.dock/autohide"] == true)
}
