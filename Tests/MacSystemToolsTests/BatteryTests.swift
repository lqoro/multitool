import Foundation
import Testing
import KitCore
@testable import MacSystemTools

private func plistData(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
}

@Test func parsesAppleSiliconBattery() throws {
    let data = try plistData([[
        "BatteryInstalled": true, "IsCharging": true, "ExternalConnected": true, "FullyCharged": false,
        "CycleCount": 312, "DesignCycleCount9C": 1000, "DesignCapacity": 6000, "AppleRawMaxCapacity": 5400,
        "MaxCapacity": 100, "CurrentCapacity": 64, "Temperature": 3150, "TimeRemaining": 95,
        "AdapterDetails": ["Watts": 96, "Name": "96W USB-C Power Adapter"],
    ]])
    let info = BatteryParsing.parseBattery(ioregPlist: data)
    #expect(info.isInstalled)
    #expect(info.cycleCount == 312)
    #expect(info.chargePercent == 64)
    #expect(info.currentMaxCapacitymAh == 5400)
    #expect(info.maximumCapacityPercent == 90)
    #expect(info.temperatureCelsius == 31.5)
    #expect(info.minutesRemaining == 95)
    #expect(info.chargerWatts == 96)
    #expect(info.chargerName == "96W USB-C Power Adapter")
}

@Test func parsesIntelBatteryAndDesktop() throws {
    let intel = BatteryParsing.parseBattery(ioregPlist: try plistData([[
        "BatteryInstalled": true, "MaxCapacity": 4000, "CurrentCapacity": 2000, "DesignCapacity": 5000, "TimeRemaining": 65_535,
    ]]))
    #expect(intel.chargePercent == 50)
    #expect(intel.maximumCapacityPercent == 80)
    #expect(intel.minutesRemaining == nil)

    let desktop = BatteryParsing.parseBattery(ioregPlist: try plistData([[String: Any]]()))
    #expect(!desktop.isInstalled)
    #expect(BatteryParsing.parseBattery(ioregPlist: Data("garbage".utf8)) == BatteryInfo())
}

@Test func mergesPowerProfile() {
    let json = """
    {"SPPowerDataType":[
      {"_name":"spbattery_information","sppower_battery_health_info":{"sppower_battery_cycle_count":40,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"97%"}},
      {"_name":"sppower_ac_charger_information","sppower_ac_charger_watts":"70","sppower_ac_charger_name":"USB-C"}
    ]}
    """
    var base = BatteryInfo()
    base.maximumCapacityPercent = 90
    let merged = BatteryParsing.merge(powerProfile: Data(json.utf8), into: base)
    #expect(merged.condition == "Good")
    #expect(merged.maximumCapacityPercent == 97)
    #expect(merged.cycleCount == 40)
    #expect(merged.chargerWatts == 70)
    #expect(merged.chargerName == "USB-C")
}

@Test func parsesAccessoryBatteries() throws {
    let json = """
    {"SPBluetoothDataType":[{"device_connected":[
      {"AirPods Pro":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%","device_batteryLevelCase":"40%","device_minorType":"Headphones"}},
      {"Speaker":{"device_minorType":"Speaker"}}
    ]}]}
    """
    let bluetooth = BatteryParsing.parseBluetoothAccessories(Data(json.utf8))
    #expect(bluetooth.count == 1)
    #expect(bluetooth[0].levels.map(\.percent) == [80, 75, 40])
    #expect(bluetooth[0].lowest == 40)

    let hid = BatteryParsing.parseIORegAccessories(try plistData([
        ["Product": "Magic Mouse", "BatteryPercent": 55], ["Product": "AirPods Pro", "BatteryPercent": 80], ["BatteryPercent": 3],
    ]))
    let merged = BatteryParsing.mergeAccessories(bluetooth, hid)
    #expect(merged.map(\.name) == ["AirPods Pro", "Magic Mouse"])
    #expect(BatteryParsing.leadingInt(" 92% ") == 92)
    #expect(BatteryParsing.timeText(minutes: 125) == "2 h 5 min")
}

@Test func realBatteryCommandsRun() async throws {
    let ioreg = try await Shell.runChecked(BatteryParsing.ioreg, BatteryParsing.batteryArguments)
    _ = BatteryParsing.parseBattery(ioregPlist: Data(ioreg.stdout.utf8))
    let power = try await Shell.runChecked(BatteryParsing.systemProfiler, BatteryParsing.powerProfileArguments)
    #expect(power.stdout.contains("SPPowerDataType"))
}
